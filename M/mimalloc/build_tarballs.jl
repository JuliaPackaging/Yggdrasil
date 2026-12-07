# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "mimalloc"
version = v"3.7.2"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/microsoft/mimalloc.git",
              "d152301e379fd5040408a9a1f60b4b0db9811ab4";
              tag="v$(version)"),
]

# Bash recipe for building across all platforms
script = raw"""
if [[ "${target}" == *-linux-musl* ]]; then
    # Musl doesn't support init-exec TLS
    CMAKE_FLAGS=(-DMI_TLS_MODEL=LOCAL_DYNAMIC)
fi

CMAKE_FLAGS+=(-DMI_NO_OPT_ARCH=ON) # who doesn't love a double negative
CMAKE_FLAGS+=(-DMI_WIN_REDIRECT=OFF)

cd $WORKSPACE/srcdir/mimalloc
cmake -B build -G Ninja \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DMI_BUILD_OBJECT=OFF \
    -DMI_INSTALL_TOPLEVEL=ON \
    -DMI_BUILD_TESTS=OFF \
    -DMI_OVERRIDE=OFF \
    "${CMAKE_FLAGS[@]}"
cmake --build build --parallel ${nproc}
cmake --install build
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libmimalloc", :libmimalloc)
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.6", preferred_gcc_version=v"6.1.0")
