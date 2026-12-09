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

# LAME 3.101 no longer bundles the mpglib MP3 decoder; it decodes with libmpg123
# instead. Without it, configure silently builds a library that cannot decode.
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} \
    --disable-static \
    --enable-decoder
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
