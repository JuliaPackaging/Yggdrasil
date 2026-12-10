# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "brotli"
version = v"1.2.1"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/google/brotli", "db24a98aed38a16de78cc05ca15cdd8dc2a0d92d"; tag="v$(version)"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/brotli
cmakeflags=(
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_C_STANDARD=99
    -DCMAKE_C_STANDARD_REQUIRED=ON
    -DCMAKE_INSTALL_PREFIX=${prefix}
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN}
)
cmake -Bbuild ${cmakeflags[@]}
cmake --build build --parallel ${nprocs}
cmake --install build
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libbrotlidec", :libbrotlidec),
    LibraryProduct("libbrotlicommon", :libbrotlicommon),
    LibraryProduct("libbrotlienc", :libbrotlienc),
    ExecutableProduct("brotli", :brotli)
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]

# Build the tarballs, and possibly a `build.jl` as well.
# GCC 4.8 does not define __ARM_64BIT_STATE on aarch64, which makes brotli's
# rbit path reverse a 32-bit value in a 64-bit register and corrupts decoding.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"5")
