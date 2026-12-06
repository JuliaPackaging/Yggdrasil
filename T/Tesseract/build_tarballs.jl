# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "Tesseract"
version = v"5.5.5"

# Collection of sources required to build Tesseract
sources = [
    GitSource("https://github.com/tesseract-ocr/tesseract.git",
                  "4292f6890aa86ef64eba32090358f40f69dd6d28"),
    DirectorySource("./bundled")
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/tesseract

atomic_patch -p1 "$WORKSPACE/srcdir/patches/disable_fast_math.patch"

./autogen.sh
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target}
make -j${nproc}
make install

install_license ./LICENSE
"""

# Tesseract 5.x calls std::filesystem in libtesseract, which needs macOS 10.15 on Intel
sources, script = require_macos_sdk("10.15", sources, script)

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct("libtesseract", :libtesseract),
    ExecutableProduct("tesseract", :tesseract),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("Giflib_jll"; compat="5.2.3"),
    Dependency("JpegTurbo_jll"),
    Dependency("libpng_jll"),
    Dependency("Libtiff_jll"; compat="4.7.2"),
    Dependency("Zlib_jll"),
    Dependency("Leptonica_jll"; compat="1.87.0"),
    Dependency("CompilerSupportLibraries_jll"),
    # Optional dependencies
    # Dependency("ICU_jll"),
    Dependency("Cairo_jll"; compat="1.16.1"),
    Dependency("Pango_jll"; compat="1.47.0"),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(
    ARGS, name, version, sources, script, platforms, products, dependencies;
    # GCC 9 for std::filesystem without -lstdc++fs
    preferred_gcc_version=v"9",
    julia_compat="1.6"
)
