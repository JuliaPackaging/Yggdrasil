# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))

name = "PRIMA"
version = v"0.7.2"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/libprima/prima.git", "e1169927f10fea330c1aae60f12e1a32c45ef5f4"; tag="v$(version)")
]

# Bash recipe for building across all platforms
script = raw"""
cd prima
cmake -S . -B build \
    -DCMAKE_INSTALL_PREFIX=$prefix \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_Fortran_FLAGS="${FFLAGS}"
cmake --build build --target install
install_license LICENCE.txt
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
platforms = expand_gfortran_versions(platforms)
platforms = filter(p -> libgfortran_version(p) != v"3", platforms)

# PRIMA passes nested (internal) procedures as actual arguments, which gfortran implements
# with trampolines on the stack by default. This marks the libraries as requiring an
# executable stack (`GNU_STACK RWE`), and glibc >= 2.41 refuses to `dlopen` such libraries
# ("cannot enable executable stack as shared object requires: Invalid argument").
# GCC >= 14, which builds only the libgfortran 5 variants, can allocate the trampolines on
# the heap instead, so the stack stays non-executable. The required runtime support in
# libgcc_s is only available on x86_64 and aarch64 Linux.
heap_trampolines(p) = Sys.islinux(p) && libc(p) == "glibc" && arch(p) in ("x86_64", "aarch64") &&
                      libgfortran_version(p) == v"5"
platforms_heap, platforms_other = filter(heap_trampolines, platforms), filter(!heap_trampolines, platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libprimac", :libprimac),
    LibraryProduct("libprimaf", :libprimaf)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    # The libraries built with `-ftrampoline-impl=heap` need
    # `__gcc_nested_func_ptr_{created,deleted}@GCC_14.0.0` from libgcc_s, which
    # CompilerSupportLibraries_jll ships from v1.3.0, the version Julia 1.12 ships.
    Dependency("CompilerSupportLibraries_jll"; compat="1.3.0"),
]

# Build the tarballs, and possibly a `build.jl` as well.
if any(should_build_platform.(triplet.(platforms_heap)))
    build_tarballs(ARGS, name, version, sources, "FFLAGS=-ftrampoline-impl=heap\n" * script,
                   platforms_heap, products, dependencies;
                   julia_compat="1.12", preferred_gcc_version=v"14")
end
if any(should_build_platform.(triplet.(platforms_other)))
    build_tarballs(ARGS, name, version, sources, script, platforms_other, products, dependencies;
                   julia_compat="1.12")
end
