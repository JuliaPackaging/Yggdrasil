# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

# Provides `YGGDRASIL_DIR`, `julia_versions`, `libjulia_platforms`, and `macos_sdks.jl`
include("../../L/libjulia/common.jl")
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "jlamrex"
version = v"0.1.0"

# Match AMReX.jl's minimum Julia version (`julia = "1.11"`).
julia_versions = filter(>=(v"1.11"), julia_versions)

sources = [
    GitSource(
        "https://github.com/henry2004y/jlamrex.git",
        "2717b3823ea8bfe99753dbe28671cf85a833ec0a",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/jlamrex

# Require CMake >= 3.21.7 from CMake_jll (matching A/AMReX and J/jlqml)
apk del cmake

CMAKE_EXTRA_FLAGS=()

if [[ "${target}" == *-apple-darwin* ]]; then
    CMAKE_EXTRA_FLAGS+=(
        -DOpenMP_CXX_FLAGS="-fopenmp=libomp"
        -DOpenMP_CXX_LIB_NAMES="omp"
        -DOpenMP_omp_LIBRARY="${libdir}/libomp.dylib"
    )
fi

if [[ "${target}" == *-mingw* ]]; then
    CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmsmpi")
else
    CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmpi")
fi

cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_FIND_ROOT_PATH=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DJulia_PREFIX=${prefix} \
    -DJLAMREX_USE_AMREX_CONFIG=OFF \
    "${CMAKE_EXTRA_FLAGS[@]}"

cmake --build build --parallel ${nproc}
cmake --install build

install_license LICENSE
"""

sources, script = require_macos_sdk("14.0", sources, script; deployment_target = "14.0")

# 1. Expand across supported Julia minor versions and C++ string ABIs (as in `J/jlqml`).
platforms = vcat(libjulia_platforms.(julia_versions)...)
platforms = expand_cxxstring_abis(platforms)

# Align platform filters with `A/AMReX` and `libcxxwrap_julia_jll`.
filter!(p -> !Sys.iswindows(p), platforms)
filter!(p -> !Sys.isfreebsd(p), platforms)
filter!(p -> libc(p) != "musl", platforms)
filter!(p -> nbits(p) == 64, platforms)
filter!(p -> arch(p) != "riscv64", platforms)
filter!(p -> cxxstring_abi(p) != "cxx03", platforms)

# 2. Expand across MPI implementations and tag CPU builds with `cuda=none`
#    where CUDA builds could exist, matching `A/AMReX`.
augment_platform_block = CUDA.augment_with(MPI.augment, "augment_mpi!")

platforms, platform_dependencies = MPI.augment_platforms(platforms)
filter!(p -> p["mpi"] != "mpitrampoline", platforms)
filter!(d -> d.pkg.name != "MPItrampoline_jll", platform_dependencies)

for platform in platforms
    if CUDA.is_supported(platform) && !haskey(platform, "cuda")
        platform["cuda"] = "none"
    end
end

products = [
    LibraryProduct("libjlamrex", :libjlamrex),
]

dependencies = [
    HostBuildDependency("CMake_jll"),
    BuildDependency(PackageSpec(; name = "libjulia_jll", version = "1.11.6")),
    Dependency("libcxxwrap_julia_jll"; compat = "0.14.14"),
    Dependency("AMReX_jll"; compat = "26.12"),
    Dependency("HDF5_jll"; compat = "2.3.0"),
    Dependency(
        PackageSpec(; name = "CompilerSupportLibraries_jll", uuid = "e66e0078-7015-5450-92f7-15fbd957f2ae");
        platforms = filter(!Sys.isbsd, platforms),
    ),
    Dependency(
        PackageSpec(; name = "LLVMOpenMP_jll", uuid = "1d63c593-3942-5779-bab2-d838dc0a180e");
        platforms = filter(Sys.isbsd, platforms),
    ),
]
append!(dependencies, platform_dependencies)

# AMReX 26.x requires GCC >= 11; GCC 13 avoids GCC 14's CXXABI_1.3.15 requirement.
build_tarballs(
    ARGS,
    name,
    version,
    sources,
    script,
    platforms,
    products,
    dependencies;
    augment_platform_block,
    julia_compat = libjulia_julia_compat(julia_versions),
    preferred_gcc_version = v"13",
)
