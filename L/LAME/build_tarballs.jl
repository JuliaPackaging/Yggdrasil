using BinaryBuilder2

name = "LAME"
version = v"3.101"

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://downloads.sourceforge.net/project/lame/lame/$(version.major).$(version.minor)/lame-$(version.major).$(version.minor).tar.gz",
                  "7578af6eebd578b2bd64e468fac4ae1f03670a7e028166e67f855674b9b6aeac"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/lame-*

# LAME 3.101's experimental ID3 Unicode code passes UTF-16 strings where it
# declares UTF-8 ones (libmp3lame/id3tag.c), and the frontend calls the *_ucs2
# ID3 functions, which lame.h no longer declares but libmp3lame still exports
# (frontend/parse.c). Newer GCC and Clang reject both; keep them warnings.
export CFLAGS="-Wno-error=incompatible-pointer-types -Wno-error=implicit-function-declaration"

# The frontend calls functions that the shared libmp3lame does not export, so
# it fails to link without a static libmp3lame: the UTF-8 ID3 functions new in
# 3.101 (in lame.h and lame.def, but missing from the export list for other
# platforms), and, with the mpg123 decoder, the internal hip_finish_pinfo.
printf '%s\n' id3tag_set_textinfo_utf8 id3tag_set_comment_utf8 hip_finish_pinfo >> include/libmp3lame.sym

FLAGS=
if [[ ${target} == *-apple-* ]]; then
    # Don't link the frontend against the SDK's libncurses and libiconv, which
    # BinaryBuilder2's auditor does not know as system libraries. This only
    # drops terminal-width detection and the Unicode ID3 tag options of `lame`.
    # langinfo.h is only used together with iconv, and parse.c fails to
    # compile with it but without iconv.
    FLAGS="ac_cv_lib_termcap_initscr=no ac_cv_lib_curses_initscr=no ac_cv_lib_ncurses_initscr=no"
    FLAGS="${FLAGS} am_cv_func_iconv=no ac_cv_header_langinfo_h=no"
fi

# LAME 3.101 no longer bundles the mpglib MP3 decoder; it decodes with libmpg123
# instead. Without it, configure silently builds a library that cannot decode.
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} \
    --disable-static \
    --enable-decoder \
    ${FLAGS}
grep -q '^#define HAVE_MPG123 1' config.h
make -j${nproc}
make install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    ExecutableProduct("lame", :lame),
    LibraryProduct("libmp3lame", :libmp3lame),
]

# The first version built by BinaryBuilder2, whose audit can't resolve the
# libraries of JLLs built by BinaryBuilder 1
target_dependencies = [
    JLLSource("mpg123_jll"; version=v"1.34.0"),
]

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    target_dependencies,
    julia_compat = "1.10",
)
