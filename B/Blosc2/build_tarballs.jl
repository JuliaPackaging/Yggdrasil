# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "Blosc2"

version = v"3.9.1"
# We add a version offset because:
# - Blosc2 2.15 is not ABI-compatible with Blosc2 2.14
#   (see the release notes <https://github.com/Blosc/c-blosc2/releases/tag/v2.15.0>)
# - Blosc2 2.20 is not ABI-compatible with Blosc2 2.18
#   (the shared library SOVERSION was increased)
# - Blosc2 2.23.1 is not ABI-compatible with Blosc2 2.23.0
#   (the shared library SOVERSION was increased)
# - Blosc2 3.2 is not ABI-compatible with Blosc2 3.1   (bumping offset to 1.0.0)
# - Blosc2 3.3 is ABI-compatible with Blosc2 3.2
# - Blosc2 3.4 is ABI-compatible with Blosc2 3.2
# - Blosc2 3.5 is not ABI-compatible with Blosc2 3.4   (bumping offset ro 2.0.0)
#   (the shared library SOVERSION was increased)
# - Blosc2 3.6 is ABI-compatible with Blosc2 3.5
# - Blosc2 3.7 is ABI-compatible with Blosc2 3.5
# - Blosc2 3.8 is ABI-compatible with Blosc2 3.5
# - Blosc2 3.9 is ABI-compatible with Blosc2 3.5
version_offset = v"2.0.0"
ygg_version = VersionNumber(version.major * 100 + version_offset.major,
                            version.minor * 100 + version_offset.minor,
                            version.patch * 100 + version_offset.patch)

# Collection of sources required to build Blosc2
sources = [
    GitSource("https://github.com/Blosc/c-blosc2.git", "cb757a7ce9bf09941eee73001f8b8aad6b40b3e3"; tag="v$(version)"),
    DirectorySource("bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/c-blosc2

# Blosc2 mis-detects whether the system headers provide `_xsetbv`
# (probably on several platforms), and on `x86_64-w64-mingw32` the
# functions have incompatible return types (although both are 64-bit
# integers).
atomic_patch -p1 ../patches/_xsetbv.patch

# Before C23 (GCC 11), a label cannot be followed by a declaration.
atomic_patch -p1 ../patches/blosclz-label.patch

# Clang on Apple does not (yet?) properly support `__builtin_cpu_supports`.
# The symbol `__cpu_model` is not provided by any standard library.
if [[ "${target}" == x86_64-apple-darwin* ]]; then
    perl -pi -e 's/#define HAVE_CPU_FEAT_INTRIN/#undef HAVE_CPU_FEAT_INTRIN/' blosc/shuffle.c
fi

# GCC only warns about a missing intrinsic and leaves an undefined symbol, and
# BinaryBuilder doesn't dlopen the aarch64 libraries to catch it.
options=(
    -DCMAKE_C_FLAGS=-Werror=implicit-function-declaration
    -DCMAKE_INSTALL_PREFIX=${prefix}
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN}
    -DCMAKE_BUILD_TYPE=Release
    -DBUILD_BENCHMARKS=OFF
    -DBUILD_EXAMPLES=OFF
    -DBUILD_FUZZERS=OFF
    -DBUILD_PLUGINS=OFF
    -DBUILD_STATIC=OFF
    -DBUILD_TESTS=OFF
    -DPREFER_EXTERNAL_LZ4=ON
    -DPREFER_EXTERNAL_ZLIB=ON
    -DPREFER_EXTERNAL_ZSTD=ON
    -DLZ4_DIR=${prefix}
    -DZLIB_NG_DIR=${prefix}
    -DZSTD_DIR=${prefix}
)
# The ELF linkers accept undefined symbols in a shared library, and
# BinaryBuilder dlopens only the x86_64-linux-gnu library. Make the link fail
# instead, as it does on macOS and Windows.
if [[ "${target}" == *-linux-* || "${target}" == *-freebsd* ]]; then
    options+=(-DCMAKE_SHARED_LINKER_FLAGS=-Wl,-z,defs)
fi

cmake -Bbuild -GNinja "${options[@]}"
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSES/*.txt
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libblosc2", :libblosc2),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("Lz4_jll"; compat="1.10.1"),
    Dependency("ZlibNG_jll"; compat="2.3.3"),
    Dependency("Zstd_jll"; compat="1.5.7"),
]

# Build the tarballs, and possibly a `build.jl` as well.
# We need at least GCC 8 for powerpc, and GCC 10 for the `vst1q_u8_x4`
# intrinsic that `shuffle-neon.c` uses on aarch64.
build_tarballs(ARGS, name, ygg_version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"10")
