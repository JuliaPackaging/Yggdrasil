# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "libdeflate"
version_str = "1.27"
version = VersionNumber(version_str)

# Collection of sources required to complete build
sources = [
    GitSource(
        "https://github.com/ebiggers/libdeflate",
        "d168ceba9e89e6db03f463dfb0b05e1cf5dd2cf3";
        tag="v$(version_str)"
    ),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/libdeflate
cmake_args=(
    -DCMAKE_INSTALL_PREFIX=${prefix}
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN}
    -DCMAKE_BUILD_TYPE=Release
    -DLIBDEFLATE_BUILD_STATIC_LIB=OFF
)
cmake "${cmake_args[@]}"
make -j${nproc}
make install
# Upstream installs libdeflate-gunzip as a hard link to libdeflate-gzip. The auditor patches
# both concurrently under per-path locks, which corrupts the shared inode, so make it a copy.
# Remove this once BinaryBuilder's `with_patchelf_lock` locks per inode rather than per path.
rm -v ${bindir}/libdeflate-gunzip${exeext}
cp -v ${bindir}/libdeflate-gzip${exeext} ${bindir}/libdeflate-gunzip${exeext}
install_license ${WORKSPACE}/srcdir/libdeflate/COPYING
"""

# This requires macOS 10.13
sources, script = require_macos_sdk("10.13", sources, script)

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line

platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libdeflate", :libdeflate)
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; preferred_gcc_version=v"13", julia_compat="1.6")
