# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "Clipper2"
version = v"3.0.0"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/PolyClipping/Clipper2.git", "1cc6b0b8de7dde29e1a2562b10591cbc3af6c9b0"; tag="Clipper2_$(version)"),
]

# Bash recipe for building across all platforms
# Code compiled against these headers must define CLIPPER2_HI_PRECISION too
script = raw"""
cd $WORKSPACE/srcdir/Clipper2/CPP/
mkdir build
cd build/
cmake -DCMAKE_INSTALL_PREFIX=$prefix \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=ON \
    -DCLIPPER2_HI_PRECISION=ON \
    -DCLIPPER2_TESTS=OFF \
    -DCLIPPER2_EXAMPLES=OFF \
    -DCLIPPER2_UTILS=OFF \
    ..
make -j${nproc}
make install

install_license ${WORKSPACE}/srcdir/Clipper2/LICENSE
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
platforms = expand_cxxstring_abis(platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libClipper2", :libClipper2),
    LibraryProduct("libClipper2Z", :libClipper2Z)
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.6", preferred_gcc_version = v"10")
