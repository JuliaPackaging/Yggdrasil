# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "Verovio"
version = v"6.4.1"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/rism-digital/verovio.git",
              "fbe8f4695ab0a123cb096e0cf92354b44f7a2fb8"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/verovio

# MinGW's header is windows.h, and the build machine's file names are case-sensitive
sed -i 's/#include <Windows.h>/#include <windows.h>/' include/win32/win_time.h
# InsertNoteInChordMode returns a bool: NULL, which is nullptr on aarch64 FreeBSD, does not convert to one
sed -i 's/if (!note) return NULL;/if (!note) return false;/' src/editortoolkit_cmn.cpp

# Verovio's C interface (tools/c_wrapper.h) as a shared library, with every input format
# it builds by default, Plaine & Easie included, and its fonts and data in share/verovio
cmake -S cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_AS_LIBRARY=ON
cmake --build build --parallel ${nproc}
cmake --install build

install_license COPYING COPYING.LESSER
"""

# Verovio is written in C++20 (<ranges>, <concepts>, <filesystem>)
sources, script = require_macos_sdk("14.0", sources, script; deployment_target="10.15")

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct("libverovio", :libverovio),
    FileProduct("share/verovio/Bravura.xml", :verovio_bravura),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll",
                           uuid="e66e0078-7015-5450-92f7-15fbd957f2ae");
               platforms=filter(!Sys.isapple, platforms)),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"12")
