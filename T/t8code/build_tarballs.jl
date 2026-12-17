# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))

name = "t8code"
version = v"4.0.12"
commit_hash = "b8cd04c03d46631c57100eb8b01c328e540d8b13"

sources = [GitSource("https://github.com/DLR-AMR/t8code", commit_hash; tag="v4.0.0-26.12"),
           DirectorySource("./bundled")]

script = raw"""
cd $WORKSPACE/srcdir/t8code

# Microsoft MPI is still 2.0 but has the required features; remove the strict 3.0 requirement
atomic_patch -p1 "${WORKSPACE}/srcdir/patches/mpi2.patch"

if [[ "${target}" == *-mingw* ]]; then
  # Show CMake where to find `mpiexec`.
  ln -s $(which mpiexec.exe) /workspace/destdir/bin/mpiexec
  # OpenCASCADE's headers mark inline members `dllexport`, which turns off MinGW's automatic
  # export of all symbols. libt8.dll would then export only those members and not its own symbols.
  export LDFLAGS="${LDFLAGS} -Wl,--export-all-symbols"
fi

cmake . \
      -B build \
      -DCMAKE_INSTALL_PREFIX=${prefix} \
      -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
      -DCMAKE_CXX_FLAGS="-std=c++20" \
      -DCMAKE_BUILD_TYPE=Release \
      -DBUILD_TESTING=OFF \
      -DP4EST_BUILD_TESTING=OFF \
      -DSC_BUILD_TESTING=OFF \
      -DINSTALL_GTEST=OFF \
      -DT8CODE_BUILD_BENCHMARKS=OFF \
      -DT8CODE_BUILD_DOCUMENTATION=OFF \
      -DT8CODE_BUILD_EXAMPLES=OFF \
      -DT8CODE_BUILD_FORTRAN_INTERFACE=OFF \
      -DT8CODE_BUILD_TESTS=OFF \
      -DT8CODE_BUILD_TUTORIALS=OFF \
      -DT8CODE_ENABLE_MPI=ON \
      -DT8CODE_ENABLE_OCC=ON

# Fixes for mingw, which is WIN32 for cmake, but uses Linux syntax
atomic_patch -p1 "${WORKSPACE}/srcdir/patches/mingw.patch"

# Fixes for "initializer element is not constant" in sc
atomic_patch -p1 "${WORKSPACE}/srcdir/patches/mpi-constants.patch"

make -C build -j ${nproc}
make -C build -j ${nproc} install
"""

# We need some C++20
# - std::visit introduced in macOS 10.14
# - range in namespace 'std::ranges' from 14.0 on
# - std::filesystem::path introduced in macOS 10.15
# target chosen as lowest working version
sources, script = require_macos_sdk("14.0", sources, script; deployment_target="10.15")

augment_platform_block = """
    using Base.BinaryPlatforms
    $(MPI.augment)
    augment_platform!(platform::Platform) = augment_mpi!(platform)
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms(; experimental=false)

# OCCT_jll is not available for armv6l
platforms = filter(p -> arch(p) != "armv6l", platforms)

platforms = expand_cxxstring_abis(platforms)

platforms, platform_dependencies = MPI.augment_platforms(platforms; MPItrampoline_compat="5.2.1")

# Avoid platforms where MPItrampoline isn't supported
platforms = filter(p -> !(p["mpi"] == "mpitrampoline" && Sys.isfreebsd(p)), platforms)
platforms = filter(p -> !(p["mpi"] == "mpitrampoline" && p["arch"] == "riscv64"), platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct(["libsc"], :libsc),
    LibraryProduct(["libp4est"], :libp4est),
    LibraryProduct(["libt8"], :libt8),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    # Zlib_jll v1.4.1, XML2_jll v2.15.5 and Libiconv_jll v1.18.1 are built with BinaryBuilder2 and only provide
    # FreeBSD 14.1 artifacts, so the x86_64 FreeBSD 13.4 build finds none and linking against libmpi fails.
    # Once https://github.com/JuliaPackaging/Yggdrasil/pull/15736 or another fix moves x86_64 FreeBSD builds to 14.1, remove the
    # XML2_jll and Libiconv_jll entries and the v"1.4.0" from Zlib_jll (libt8 links libz, so Zlib_jll stays).
    Dependency(PackageSpec(name="Zlib_jll", uuid="83775a58-1f1d-513f-b197-d71354ab007a"), v"1.4.0";
               compat="1.2.12"),
    BuildDependency(PackageSpec(name="XML2_jll", uuid="02c8fc9c-b97f-50b9-bbe4-9be30ff0a78a", version="2.15.4")),
    BuildDependency(PackageSpec(name="Libiconv_jll", uuid="94ce4f54-9a6c-5748-9c1c-f9c7231a4531", version="1.18.0")),
    # OCCT sonames carry major.minor (libTKernel.so.7.9): a new minor is ABI-breaking
    Dependency(PackageSpec(name="OCCT_jll", uuid="baad4e97-8daa-5946-aac2-2edac59d34e1"); compat="~7.9.3"),
]
append!(dependencies, platform_dependencies)

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               augment_platform_block, julia_compat="1.10", preferred_gcc_version = v"13.2.0", clang_use_lld=false)
