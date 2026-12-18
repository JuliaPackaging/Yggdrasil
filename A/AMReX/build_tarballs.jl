# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))

name = "AMReX"
version_string = "26.12"
# version = VersionNumber(version_string)
version = v"26.12.1"            # Bump version to remove Fortran support

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://github.com/AMReX-Codes/amrex/releases/download/$(version_string)/amrex-$(version_string).tar.gz",
                  "1d4f3fa5b603d1ce212384457623c3eb9ff7aca1ccafbb85d161dc080a65b9f6"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/amrex

# AMReX requires CMake 3.25; use the one from CMake_jll
apk del cmake

# Correct HDF5 compiler wrappers
perl -pi -e 's+-I/workspace/srcdir/hdf5-1[.]14[.]./src/H5FDsubfiling++' $(which h5pcc)

if [[ "${target}" == *-apple-* ]]; then
    # AMReX unconditionally uses `std::ostringstream::view()` (C++20, P2495), which
    # is not yet available in the libc++/libstdc++ headers shipped with some of
    # our cross toolchains even though the compiler itself accepts `-std=c++20`.
    # Replace it with the equivalent (if slightly less efficient) `.str()`, which
    # has been available since C++98 and works everywhere.
    for f in Src/Base/AMReX_Print.H Src/Base/AMReX_VisMF.cpp Src/Base/AMReX_VisMF.H \
             Src/Base/AMReX_FabArrayUtility.H Src/Base/AMReX_ParmParse.cpp \
             Src/Base/AMReX.cpp Src/Base/AMReX_Utility.cpp; do
        sed -i 's/\.view()/\.str()/g' "${f}"
    done
fi

if [[ "${target}" == *-apple-* ]]; then
    # Install libdispatch. This is required for the MacOS linker.
    # It should probably have been put into the root file system.
    # This requires GCC 14 or later.
    apk add libdispatch libdispatch-dev --repository=http://dl-cdn.alpinelinux.org/alpine/v3.17/community
fi

if [[ "${target}" == *-apple-* ]]; then
    if grep -q MPICH_NAME ${prefix}/include/mpi.h; then
        # MPICH's pkgconfig file "mpich.pc" lists these options:
        #     Libs:     -framework OpenCL -Wl,-flat_namespace -Wl,-commons,use_dylibs -L${libdir} -lmpi -lpmpi -lm    -lpthread
        #     Cflags:   -I${includedir}
        # cmake doesn't know how to handle the "-framework OpenCL" option
        # and wants to use "-framework" as a stand-alone option. This fails,
        # and cmake concludes that MPI is not available.
        # We also omit "-flat_namespace" and "-commons,use_dylibs". MPICH
        # needs them only for its Fortran bindings, whose MPI constants
        # (e.g. MPI_BOTTOM, MPI_IN_PLACE) live in common blocks, and AMReX is
        # built without Fortran. A flat namespace would let dyld bind `omp_*`
        # to libgomp, which CompilerSupportLibraries_jll loads, instead of
        # libomp.
        mpiopts="-DMPI_C_ADDITIONAL_INCLUDE_DIRS='' -DMPI_C_LIBRARIES='-lmpi;-lpmpi' -DMPI_CXX_ADDITIONAL_INCLUDE_DIRS='' -DMPI_CXX_LIBRARIES='-lmpi;-lpmpi'"
    fi
elif [[ "${target}" == x86_64-w64-mingw32 ]]; then
    mpiopts="-DMPI_HOME=${prefix} -DMPI_GUESS_LIBRARY_NAME=MSMPI -DMPI_C_LIBRARIES=msmpi64 -DMPI_CXX_LIBRARIES=msmpi64"
elif [[ "${target}" == *-mingw* ]]; then
    mpiopts="-DMPI_HOME=${prefix} -DMPI_GUESS_LIBRARY_NAME=MSMPI"
else
    mpiopts=
fi

if [[ "${target}" == *-mingw32* ]]; then
    # AMReX requires a parallel HDF5 library
    hdf5opts="-DAMReX_HDF5=OFF"
else
    hdf5opts="-DAMReX_HDF5=ON"
fi

if [[ "${bb_full_target}" == *-cuda+[0-9]* ]]; then
    # nvcc's temporary files overflow the sandbox's /tmp
    export TMPDIR=${WORKSPACE}/tmpdir
    mkdir -p ${TMPDIR}

    # - nvcc searches `lib64`, the CUDA SDK uses `lib`.
    # - The CUDA libraries require newer glibc symbols than we link against;
    #   this matters for the executables CMake builds while configuring.
    # - The linker needs to find `libcudadevrt` and `libcudart`.
    # - Relocatable device code does not work across shared library boundaries.
    # - Link the shared CUDA runtime that CUDA_Runtime_jll provides. nvcc
    #   defaults to the static runtime, also when CMake checks the compiler.
    cudaopts=(
        -DAMReX_GPU_BACKEND=CUDA
        -DAMReX_GPU_RDC=OFF
        -DCMAKE_CUDA_COMPILER=${prefix}/cuda/bin/nvcc
        -DCMAKE_CUDA_HOST_COMPILER=${CXX}
        -DCMAKE_CUDA_FLAGS="-L${prefix}/cuda/lib --cudart=shared"
        -DCMAKE_CUDA_RUNTIME_LIBRARY=Shared
        -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHS}"
        -DCMAKE_EXE_LINKER_FLAGS="-Wl,--allow-shlib-undefined"
        -DCMAKE_SHARED_LINKER_FLAGS="-L${prefix}/cuda/lib"
        -DCUDAToolkit_ROOT=${prefix}/cuda
    )
else
    cudaopts=(-DAMReX_GPU_BACKEND=NONE)
fi

export MPITRAMPOLINE_CC=${CC}
export MPITRAMPOLINE_CXX=${CXX}

cmake \
    -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    -DAMReX_FORTRAN=OFF \
    -DAMReX_MPI=ON \
    -DAMReX_OMP=ON \
    -DAMReX_PARTICLES=ON \
    -DBUILD_SHARED_LIBS=ON \
    ${hdf5opts} \
    ${mpiopts} \
    "${cudaopts[@]}"
cmake --build build --parallel ${nproc}
cmake --install build

if [[ "${target}" == *-mingw* ]]; then
    # Move all shared libraries to `${libdir}`.
    # Ref: <https://github.com/JuliaPackaging/Yggdrasil/issues/7968>.
    mv -v ${prefix}/lib/*.${dlext} ${libdir}/.
fi

install_license LICENSE
"""

sources, script = require_macos_sdk("14.0", sources, script)

augment_platform_block = CUDA.augment_with(MPI.augment, "augment_mpi!")

# The products that we will ensure are always built
products = [
    LibraryProduct("libamrex_3d", :libamrex)
]

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
platforms = expand_cxxstring_abis(platforms)

# We cannot build with musl since AMReX requires the `fegetexcept` GNU API
platforms = filter(p -> libc(p) ≠ "musl", platforms)

mpi_platforms, mpi_dependencies = MPI.augment_platforms(platforms)
# Don't build for MPItrampoline, to reduce the number of builds
filter!(p -> p["mpi"] ≠ "mpitrampoline", mpi_platforms)
filter!(d -> d.pkg.name ≠ "MPItrampoline_jll", mpi_dependencies)

# CUDA platforms (x86_64 only; nvcc is not a cross compiler).
# - AMReX requires CUDA 12.2 or later.
# - cudafe++ from CUDA 12.8 and 13.0 crashes on AMReX ("internal error: assertion
#   failed at: lexical.c ... in find_allocated_name_reference"); CUDA 13.2 works.
# - A cuda=13.2 artifact also matches newer CUDA 13 toolkits.
cuda_platforms = CUDA.supported_platforms(; min_version=v"13.2", max_version=v"13.2.999")
filter!(p -> arch(p) == "x86_64", cuda_platforms)
cuda_platforms = expand_cxxstring_abis(cuda_platforms)
cudampi_platforms, cudampi_dependencies = MPI.augment_platforms(cuda_platforms)
# Limit the number of CUDA builds
filter!(p -> p["mpi"] in ("mpiabi", "mpich"), cudampi_platforms)
filter!(d -> d.pkg.name ≠ "MPItrampoline_jll", cudampi_dependencies)

# Build only for GPUs with good Float64 performance (A100, H100/H200, B200);
# the other GPUs run Float64 at 1/32 or less of their Float32 speed.
# The PTX for sm_80 lets every newer GPU run the code via JIT compilation.
const fp64_gpu_archs = ["80", "90", "100"]
function amrex_cuda_archs(platform)
    archs = filter(in(fp64_gpu_archs), CUDA.cuda_gpu_archs(platform))
    return join(["$(arch)-real" for arch in archs], ";") * ";$(first(archs))-virtual"
end

all_platforms = [mpi_platforms; cudampi_platforms]
# The CPU builds need a `cuda=none` tag where CUDA builds could exist
for platform in all_platforms
    if CUDA.is_supported(platform) && !haskey(platform, "cuda")
        platform["cuda"] = "none"
    end
end

# Windows does not support parallel HDF5
hdf5_platforms = filter(!Sys.iswindows, all_platforms)

# Dependencies that must be installed before this package can be built
dependencies = [
    HostBuildDependency(PackageSpec(; name="CMake_jll")),
    # For OpenMP we use libomp from `LLVMOpenMP_jll` where we use LLVM as compiler (BSD
    # systems), and libgomp from `CompilerSupportLibraries_jll` everywhere else.
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll", uuid="e66e0078-7015-5450-92f7-15fbd957f2ae");
               platforms=filter(!Sys.isbsd, all_platforms)),
    Dependency(PackageSpec(name="HDF5_jll"); compat="2.3.0", platforms=hdf5_platforms),
    Dependency(PackageSpec(name="LLVMOpenMP_jll", uuid="1d63c593-3942-5779-bab2-d838dc0a180e");
               platforms=filter(Sys.isbsd, all_platforms)),
]
append!(dependencies, CUDA.required_dependencies(all_platforms))

# Build the tarballs, and possibly a `build.jl` as well.
# - GCC 4 is too old: AMReX requires C++14, and thus at least GCC 5
# - AMReX requires C++17, and at least GCC 8 to provide the <filesystem> header
# - GCC 8.1.0 suffers from an ICE, so we use GCC 9 instead
# - AMReX requires GCC 11
# - We use GCC 13: GCC 14's code needs `__cxa_call_terminate`
#   (CXXABI_1.3.15), which the libstdc++ that Julia 1.10 ships doesn't have
# - On macOS we use GCC 14, which the libdispatch-based macOS linker requires
#   (C++ uses Clang and libc++ there)
for platform in all_platforms
    should_build_platform(triplet(platform)) || continue
    is_cuda = get(tags(platform), "cuda", "none") != "none"
    _dependencies = copy(dependencies)
    _script = script
    if is_cuda
        append!(_dependencies, cudampi_dependencies)
        _script = "CUDA_ARCHS=\"$(amrex_cuda_archs(platform))\"\n" * script
    else
        append!(_dependencies, mpi_dependencies)
    end
    build_tarballs(ARGS, name, version, sources, _script, [platform], products, _dependencies;
                   augment_platform_block,
                   julia_compat="1.10",
                   lazy_artifacts=true,
                   lock_microarchitecture=false,
                   # Code built with GCC 14 needs `__cxa_call_terminate`
                   # (CXXABI_1.3.15), which Julia 1.10's libstdc++ lacks. On macOS,
                   # C++ uses Clang and libc++, so the GCC version doesn't affect
                   # the generated code there; we use GCC 14 since the macOS linker
                   # setup (libdispatch, see the build script) requires it.
                   preferred_gcc_version=Sys.isapple(platform) ? v"14" : v"13",
                   # The build host may lack the CUDA driver that the CUDA builds link
                   dont_dlopen=is_cuda)
end
