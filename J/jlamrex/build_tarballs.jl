# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

# Provides `YGGDRASIL_DIR`, `julia_versions`, `libjulia_platforms`, `fancy_toys.jl`,
# and `macos_sdks.jl`
include("../../L/libjulia/common.jl")
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

# Limit to Julia 1.13–1.14 (dropping < 1.13 and 1.15-DEV) to keep the number of
# release assets below GitHub's secondary rate limit during registration.
filter!(v -> v"1.13" <= v < v"1.15", julia_versions)

name = "jlamrex"
version = v"0.1.0"

sources = [
    GitSource(
        "https://github.com/henry2004y/jlamrex.git",
        "2717b3823ea8bfe99753dbe28671cf85a833ec0a";
        tag = "v$(version)",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/jlamrex

# Require CMake >= 3.21.7 from CMake_jll (matching AMReX and jlqml)
apk del cmake

CMAKE_EXTRA_FLAGS=()

if [[ "${target}" == *-apple-darwin* || "${target}" == *-freebsd* ]]; then
    CMAKE_EXTRA_FLAGS+=(
        -DOpenMP_CXX_FLAGS="-fopenmp=libomp"
        -DOpenMP_CXX_LIB_NAMES="omp"
        -DOpenMP_omp_LIBRARY="${libdir}/libomp.${dlext}"
    )
fi

if [[ "${bb_full_target}" == *-cuda+[0-9]* ]]; then
    # nvcc's temporary files overflow the sandbox's /tmp
    export TMPDIR=${WORKSPACE}/tmpdir
    mkdir -p ${TMPDIR}

    # Match AMReX CUDA build setup: link shared CUDA runtime from CUDA_Runtime_jll
    # and use AMReXConfig.cmake so AMReX_CUDA / AMReX_GPU_RDC=OFF flags propagate cleanly.
    CMAKE_EXTRA_FLAGS+=(
        -DJLAMREX_USE_AMREX_CONFIG=ON
        -DCMAKE_CUDA_COMPILER=${prefix}/cuda/bin/nvcc
        -DCMAKE_CUDA_HOST_COMPILER=${CXX}
        -DCMAKE_CUDA_FLAGS="-L${prefix}/cuda/lib --cudart=shared"
        -DCMAKE_CUDA_RUNTIME_LIBRARY=Shared
        -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHS}"
        -DCMAKE_EXE_LINKER_FLAGS="-Wl,--allow-shlib-undefined"
        -DCMAKE_SHARED_LINKER_FLAGS="-L${prefix}/cuda/lib -Wl,--allow-shlib-undefined"
        -DCUDAToolkit_ROOT=${prefix}/cuda
    )
else
    CMAKE_EXTRA_FLAGS+=(-DJLAMREX_USE_AMREX_CONFIG=OFF)
    if [[ "${bb_full_target}" == *-mpi+mpiabi* ]]; then
        CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmpi_abi")
    elif [[ "${target}" == *-mingw* ]]; then
        CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmsmpi")
    else
        CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmpi")
    fi
fi

cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_FIND_ROOT_PATH=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DJulia_PREFIX=${prefix} \
    "${CMAKE_EXTRA_FLAGS[@]}"

cmake --build build --parallel ${nproc}
cmake --install build

install_license LICENSE
"""

sources, script = require_macos_sdk("14.0", sources, script; deployment_target = "14.0")

augment_platform_block = CUDA.augment_with(MPI.augment, "augment_mpi!")

products = [
    LibraryProduct("libjlamrex", :libjlamrex),
]

# 1. CPU platforms: expand across supported Julia minor versions and C++ string ABIs.
cpu_platforms = vcat(libjulia_platforms.(julia_versions)...)
# AMReX does not support musl (requires the GNU `fegetexcept` API).
filter!(p -> libc(p) != "musl", cpu_platforms)
# jlamrex v0.1.0 uses POSIX `sigaction`/`SIGBUS` in init/finalize (no Windows support yet).
filter!(p -> !Sys.iswindows(p), cpu_platforms)
# Restrict to 64-bit platforms (jlamrex C-ABI casts pointers via `uint64_t` and targets 64-bit HPC).
filter!(p -> nbits(p) == 64, cpu_platforms)
cpu_platforms = expand_cxxstring_abis(cpu_platforms)

# Tag CPU builds with `cuda=none` where CUDA builds could exist (matching `AMReX`).
for platform in cpu_platforms
    if CUDA.is_supported(platform) && !haskey(platform, "cuda")
        platform["cuda"] = "none"
    end
end

# 2. CUDA platforms (x86_64-linux-gnu, CUDA 13.2, matching `AMReX`).
cuda_base = CUDA.supported_platforms(; min_version = v"13.2", max_version = v"13.2.999")
filter!(p -> arch(p) == "x86_64", cuda_base)
cuda_platforms = Platform[]
for jv in julia_versions, p in cuda_base
    cp = deepcopy(p)
    cp["julia_version"] = string(jv)
    push!(cuda_platforms, cp)
end
cuda_platforms = expand_cxxstring_abis(cuda_platforms)

# Match `AMReX`'s FP64 GPU architectures (A100, H100/H200, B200 + PTX for sm_80).
const fp64_gpu_archs = ["80", "90", "100"]
function amrex_cuda_archs(platform)
    archs = filter(in(fp64_gpu_archs), CUDA.cuda_gpu_archs(platform))
    return join(["$(arch)-real" for arch in archs], ";") * ";$(first(archs))-virtual"
end

# 3. Expand across MPI implementations matching `AMReX` (no MPItrampoline;
#    CUDA builds limited to mpiabi and mpich).
all_platforms, mpi_dependencies = MPI.augment_platforms([cpu_platforms; cuda_platforms])
filter!(p -> p["mpi"] != "mpitrampoline", all_platforms)
filter!(p -> !(get(tags(p), "cuda", "none") != "none" && !(p["mpi"] in ("mpiabi", "mpich"))), all_platforms)
filter!(d -> d.pkg.name != "MPItrampoline_jll", mpi_dependencies)

dependencies = [
    # jlamrex / AMReXConfig.cmake require CMake >= 3.21.7 (and >= 3.25 for CUDA archs)
    HostBuildDependency(PackageSpec(; name = "CMake_jll", version = "3.31.9")),
    BuildDependency(PackageSpec(; name = "libjulia_jll", version = "1.11.6")),
    Dependency("libcxxwrap_julia_jll"; compat = "0.14.14"),
    Dependency("AMReX_jll"; compat = "26.12"),
    Dependency("HDF5_jll"; compat = "2.3.0"),
    Dependency(
        PackageSpec(; name = "CompilerSupportLibraries_jll", uuid = "e66e0078-7015-5450-92f7-15fbd957f2ae");
        platforms = filter(!Sys.isbsd, all_platforms),
    ),
    Dependency(
        PackageSpec(; name = "LLVMOpenMP_jll", uuid = "1d63c593-3942-5779-bab2-d838dc0a180e");
        platforms = filter(Sys.isbsd, all_platforms),
    ),
]
append!(dependencies, mpi_dependencies)
append!(dependencies, CUDA.required_dependencies(all_platforms))

# AMReX 26.x requires GCC >= 11; GCC 13 avoids GCC 14's CXXABI_1.3.15 requirement.
for platform in all_platforms
    should_build_platform(triplet(platform)) || continue
    is_cuda = get(tags(platform), "cuda", "none") != "none"
    _script = is_cuda ? "CUDA_ARCHS=\"$(amrex_cuda_archs(platform))\"\n" * script : script
    build_tarballs(
        ARGS,
        name,
        version,
        sources,
        _script,
        [platform],
        products,
        dependencies;
        augment_platform_block,
        lazy_artifacts = true,
        julia_compat = libjulia_julia_compat(julia_versions),
        preferred_gcc_version = v"13",
        dont_dlopen = is_cuda,
    )
end
