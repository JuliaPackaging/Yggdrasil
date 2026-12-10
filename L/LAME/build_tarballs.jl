using BinaryBuilder2

name = "LAME"
version = v"4.1"

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://downloads.sourceforge.net/project/lame/lame/$(version.major).$(version.minor)/lame-$(version.major).$(version.minor).tar.gz",
                  "9e429838b6f7d222c1c8b13aba22adf51a3dbb5e85ef835a1a9dc3d17967bb11"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/lame-*

FLAGS=
if [[ ${target} == *-apple-* ]]; then
    # Don't link the frontend against the SDK's terminal library and libiconv,
    # which BinaryBuilder2's auditor does not know as system libraries
    # (https://github.com/JuliaPackaging/BinaryBuilder2.jl/issues/245). This
    # only drops terminal-width detection and the Unicode ID3 tag options of
    # `lame`. configure has no switch for the terminal library, so skip its
    # search loop.
    grep -q 'for lame_termcap_lib in termcap curses ncurses; do' configure
    sed -i 's/for lame_termcap_lib in termcap curses ncurses; do/for lame_termcap_lib in; do/' configure
    FLAGS="am_cv_func_iconv=no"
fi
if [[ ${target} == *-mingw* || ${target} == i686-linux-musl ]]; then
    # LAME's default hardening includes -fstack-protector-strong (and
    # _FORTIFY_SOURCE), which on Windows links libssp-0.dll, which we don't
    # ship, and on i686-linux-musl needs __stack_chk_fail_local, which the
    # toolchain lacks. configure's probe links a program without any stack
    # buffer and so accepts the flag anyway.
    FLAGS="--disable-hardening"
fi

# Since 3.101, LAME no longer bundles the mpglib MP3 decoder; it decodes with
# libmpg123 instead. Without it, configure silently builds a library that
# cannot decode.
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
