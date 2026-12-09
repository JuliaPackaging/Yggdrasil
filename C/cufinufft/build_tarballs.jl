# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using BinaryBuilderBase

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

# Build script for the CUDA part of FINUFFT
# Builds for all compatible CUDA platforms, but without microarchitecture expansion (not
# needed for CUDA cuda, and would produce a giant amount of artifacts)

name = "cufinufft"
version = v"2.6.0"
commit_hash = "dba30cc661af060250d1720f79e7828f0489976a" # 2.6.0
preferred_gcc_version = v"13" # Will not build otherwise
julia_compat = "1.10" # = FINUFFT.jl compat

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/flatironinstitute/finufft.git", commit_hash; tag="v$(version)")
]

# Build script: cufinufft, all possible archs available for each CUDA version
# - CMake toolchain looks for compiler in CUDA_PATH/bin/nvcc
#   and libs in CUDA_PATH/lib64, so create link.
# - Need higher version of CMake, so remove existing
script = raw"""
cd $WORKSPACE/srcdir/finufft*/
apk del cmake

# CUDA compilation can run out of storage
mkdir $WORKSPACE/tmpdir
export TMPDIR=$WORKSPACE/tmpdir

export CUDA_PATH="$prefix/cuda"
ln -s $prefix/cuda/lib $prefix/cuda/lib64

mkdir build && cd build
cmake .. \
    -DCMAKE_PREFIX_PATH="${prefix}" \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DCMAKE_TOOLCHAIN_FILE="${CMAKE_TARGET_TOOLCHAIN}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DFINUFFT_FFTW_SUFFIX="" \
    -DFINUFFT_USE_CPU=OFF \
    -DFINUFFT_USE_CUDA=ON \
    -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHS}" \
    -DFINUFFT_STATIC_LINKING="OFF"
cmake --build . --parallel $nproc
cmake --install .

unlink $prefix/cuda/lib64
"""

# Build for all supported CUDA >= v12.4, which is minimum supported by library
platforms = expand_cxxstring_abis(CUDA.supported_platforms(min_version=v"12.4"))

# Cmake toolchain breaks on aarch64, so only x86_64 for now
filter!(p -> arch(p)=="x86_64", platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libcufinufft", :libcufinufft)
]

# Dependencies that must be installed before this package can be built
# NVTX_jll is needed for nvToolsExt. (tested with v3.1.0+2)
# CMake needs higher version than what is bundled
dependencies = [Dependency("NVTX_jll"),
                HostBuildDependency(PackageSpec(; name="CMake_jll", version = v"3.31.9+0"))]

for platform in platforms
    should_build_platform(triplet(platform)) || continue

    # Static SDK is used in CMake toolchain
    cuda_deps = CUDA.required_dependencies(platform; static_sdk=true)

    # Build for all major archs supported by SDK
    # See https://en.wikipedia.org/wiki/CUDA
    cuda_ver = VersionNumber(platform["cuda"])

    if cuda_ver >= v"13" # 13.0+
        # Build native cubins for major archs from 7.5 (Turing) and up; include 7.5 PTX as a forward-compat fallback
        cuda_archs = "75;80-real;90-real;100-real;110-real;120-real"
    elseif cuda_ver >= v"12.1" # 12.1-12.9
        # sm_90 works for CUDA v12.1 and up, due to use of atomic operations
        cuda_archs = "60;70;80;90"
    elseif cuda_ver >= v"12.0" # 12.0
        # sm_52 required for alloca from CUDA v12.0 and up
        cuda_archs = "60;70;80"
    else # < 12.0
        cuda_archs = "50;60;70;80"
    end

    # We can switch to this helper for selecting archs,
    # at the expense of larger artifact sizes and longer
    # build times.
    #archs = CUDA.cuda_gpu_archs(platform)
    #cuda_archs = join(archs, ";")

    arch_line = "export CUDA_ARCHS=\"$cuda_archs\"\n"
    platform_script = arch_line * script

    build_tarballs(ARGS, name, version, sources, platform_script, [platform],
                   products, [dependencies; cuda_deps];
                   preferred_gcc_version=preferred_gcc_version,
                   julia_compat=julia_compat,
                   augment_platform_block=CUDA.augment,
                   lazy_artifacts=true
                   )
end
