using BinaryBuilder2

name = "mpg123"
version = v"1.34.1"

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://downloads.sourceforge.net/sourceforge/mpg123/mpg123-$(version).tar.bz2",
                  "e96ff1978a60511fa2e23c06bcd056d81f57e2a11de7d3dcbbaca71975fcb0ad"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/mpg123-*/
sed -i "s/ -ffast-math//" configure

AUDIO_FLAGS=
if [[ ${target} == *-apple-* ]]; then
    # Don't build the OpenAL output module: Apple deprecated OpenAL.framework,
    # and BinaryBuilder2's auditor does not know it as a system library.
    AUDIO_FLAGS=--with-audio=coreaudio,dummy
fi

./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} --enable-int-quality ${AUDIO_FLAGS}
make -j${nproc}
make install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libmpg123", :libmpg123),
    LibraryProduct("libout123", :libout123),
    ExecutableProduct("mpg123", :mpg123),
    ExecutableProduct("mpg123-id3dump", :mpg123_id3dump),
    ExecutableProduct("mpg123-strip", :mpg123_strip),
    ExecutableProduct("out123", :out123),
]

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    julia_compat = "1.10",
)

# Build trigger: 1
