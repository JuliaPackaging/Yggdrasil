# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "CaDiCaL"
version = v"3.0.1"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/arminbiere/cadical.git",
              "c60730422e758ef1cebe7aeddf2dda31c996bf04"),
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/cadical

# `configure` runs its feature-test programs, which is impossible when
# cross-compiling; see the patch for details.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/cadical-cross-compile.patch

# `configure` only enables `-O3` for compilers named `g++`/`clang++` (ours is
# `c++`), so request it explicitly. `-fPIC` instead of the `-fpic` that
# `-shared` would add avoids GOT size limits on some architectures.
mkdir build && cd build
../configure -shared -fPIC -O3
make -j${nproc} libcadical.so

# The makefile always names the library `libcadical.so`, whatever the target.
install -Dvm 755 libcadical.so "${libdir}/libcadical.${dlext}"
install -Dvm 644 ../src/ccadical.h "${includedir}/ccadical.h"
install_license ../LICENSE
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct("libcadical", :libcadical),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("CompilerSupportLibraries_jll"),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"9")
