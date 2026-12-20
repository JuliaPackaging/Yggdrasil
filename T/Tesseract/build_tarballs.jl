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

if [[ "${target}" == *-apple-darwin* ]] || [[ "${target}" == x86_64-w64-mingw32* ]]; then
    # CMake on macOS, where libtool links libtesseract with `-r`, which ld64.lld does not
    # implement, and on 64-bit Windows, where GCC cannot write the unwind information of
    # the AVX-512 dot product, which is therefore left out there (AVX2 is used instead).
    # Tesseract asks for CMake 3.22; the image's is 3.21, so CMake_jll's is used.
    # LEPT_TIFF_RESULT=0 answers the test CMake cannot run when cross-compiling:
    # Leptonica_jll is built with TIFF.
    apk del cmake

    # Tesseract's dot products without -ffast-math, as disable_fast_math.patch does for autotools
    sed -i 's/ -O3 -ffast-math"/ -O3"/' CMakeLists.txt
    # MinGW's socket library is libws2_32.a, and the build machine's file names are case-sensitive
    sed -i 's/set(LIB_Ws2_32 Ws2_32)/set(LIB_Ws2_32 ws2_32)/' CMakeLists.txt

    AVX512_OPTION=
    if [[ "${target}" == x86_64-w64-mingw32* ]]; then
        AVX512_OPTION=-DHAVE_AVX512F=OFF
    fi

    cmake -S . -B build \
        -DCMAKE_INSTALL_PREFIX=${prefix} \
        -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=ON \
        -DBUILD_TRAINING_TOOLS=OFF \
        -DOPENMP_BUILD=OFF \
        -DDISABLE_ARCHIVE=ON \
        -DDISABLE_CURL=ON \
        -DENABLE_CCACHE=OFF \
        -DENABLE_PRECOMPILED_HEADERS=OFF \
        -DLEPT_TIFF_RESULT=0 \
        ${AVX512_OPTION}
    cmake --build build --parallel ${nproc}
    cmake --install build
else
    atomic_patch -p1 "$WORKSPACE/srcdir/patches/disable_fast_math.patch"

    if [[ "${target}" == aarch64-linux-* ]]; then
        # GCC 11.1 cannot inline vdotq_s32 into a function with target("+dotprod"),
        # so the optional SDOT dot product of ARMv8.2 is left out (NEON is still used)
        sed -i 's/^#    if __GNUC__ >= 10$/#    if 0/' src/arch/intsimdmatrixneon.cpp
    fi

    ./autogen.sh
    ./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target}
    make -j${nproc}
    make install
fi

install_license ./LICENSE
"""

# Tesseract 5.x calls std::filesystem in libtesseract, which needs macOS 10.15 on Intel
sources, script = require_macos_sdk("10.15", sources, script)

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    # CMake names the Windows library libtesseract55.dll
    LibraryProduct(["libtesseract", "libtesseract55"], :libtesseract),
    ExecutableProduct("tesseract", :tesseract),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    HostBuildDependency("CMake_jll"),
    Dependency("Giflib_jll"; compat="5.2.3"),
    Dependency("JpegTurbo_jll"),
    Dependency("libpng_jll"),
    Dependency("Libtiff_jll"; compat="~4.7.2"),
    Dependency("Zlib_jll"),
    Dependency("Leptonica_jll"; compat="~1.87.0"),
    Dependency("CompilerSupportLibraries_jll"),
    # Optional dependencies
    # Dependency("ICU_jll"),
    Dependency("Cairo_jll"; compat="1.16.1"),
    Dependency("Pango_jll"; compat="1.47.0"),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(
    ARGS, name, version, sources, script, platforms, products, dependencies;
    # GCC 11: libLerc, which Libtiff_jll links, needs GLIBCXX_3.4.29
    preferred_gcc_version=v"11",
    julia_compat="1.6"
)
