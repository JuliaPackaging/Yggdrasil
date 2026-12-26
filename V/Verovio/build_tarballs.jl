# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "Verovio"
version = v"6.5.0"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/rism-digital/verovio.git",
              "7b6b58d8201a1f42245a09f20c024806bd9ae6ec"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/verovio

# win_time.h gives Microsoft's compiler a timeval and gettimeofday; MinGW has both in
# <sys/time.h>, and its timeval, which vrv.h declares, would clash with win_time.h's
sed -i 's|#include "win_time.h"|#ifdef __MINGW32__\n#include <sys/time.h>\n#else\n#include "win_time.h"\n#endif|' src/vrv.cpp
# InsertNoteInChordMode returns a bool: NULL, which is nullptr on aarch64 FreeBSD, does not convert to one
sed -i 's/if (!note) return NULL;/if (!note) return false;/' src/editortoolkit_cmn.cpp
# The Humdrum reader's debugging lines, left in 6.5.0 at the start of a line ("ENTERING SET TIMESIG", "GOT HERE AAA"),
# which print to standard error each time it reads a time signature or a mensuration; each a whole statement
sed -i '/^cerr << /d' src/iohumdrum.cpp
# The messages of the Plaine & Easie reader as plain strings: GCC 13 cannot build a std::map of std::format_string
# ('this' is not a constant expression), and they are formatted at run time anyway (StringFormatDynamic)
sed -i 's/std::map<int, std::format_string<std::string>> PAEInput::s_errCodes/std::map<int, std::string_view> PAEInput::s_errCodes/; s/s_errCodes.at(errCode).get()/s_errCodes.at(errCode)/' src/iopae.cpp
sed -i 's/static const std::map<int, std::format_string<std::string>> s_errCodes;/static const std::map<int, std::string_view> s_errCodes;/' include/vrv/iopae.h
# FreeBSD's libc++ has no std::from_chars for floating point, as macOS's, for which Verovio leaves this definition out:
# there pugixml reads numbers with strtod, in the C locale, which is Julia's
if [[ "${target}" == *-freebsd* ]]; then
    sed -i '/add_compile_definitions(PUGIXML_CHARCONV_FLOAT)/d' cmake/CMakeLists.txt
fi

# Verovio's C interface (tools/c_wrapper.h) as a shared library, with every input format it
# builds by default, Humdrum and Plaine & Easie included, and its fonts and data in share/verovio
cmake -S cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_AS_LIBRARY=ON
cmake --build build --parallel ${nproc}
cmake --install build

install_license COPYING COPYING.LESSER
"""

# Verovio is written in C++20 (<ranges>, <concepts>, <filesystem>, and from 6.5.0 <format>): the libc++ of the
# macOS 15.0 SDK has std::format, whose floating-point std::to_chars macOS has from 13.3
sources, script = require_macos_sdk("15.0", sources, script; deployment_target="13.3")

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct("libverovio", :libverovio),
    FileProduct("share/verovio/fonts/Bravura_metadata.json", :verovio_bravura),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll",
                           uuid="e66e0078-7015-5450-92f7-15fbd957f2ae");
               platforms=filter(!Sys.isapple, platforms)),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"13")
