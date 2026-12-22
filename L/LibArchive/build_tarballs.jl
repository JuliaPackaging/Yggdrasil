# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "LibArchive"
version = v"3.8.12"

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://www.libarchive.org/downloads/libarchive-$(version).tar.xz",
                  "eee4c0cd98fd69ca77fa1d8aaca8fc5ecbb93551f3f577ab4fa81cee86faa950"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/libarchive-*/
export CPPFLAGS="-I${includedir}"
./configure --prefix=${prefix} \
    --build=${MACHTYPE} \
    --host=${target} \
    --with-expat \
    --with-openssl \
    --without-xml2 \
    --without-xmllite \
    --without-nettle \
    --disable-static
make -j${nproc}
make install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libarchive", :libarchive),
    ExecutableProduct("bsdcat", :bsdcat),
    ExecutableProduct("bsdcpio", :bsdcpio),
    ExecutableProduct("bsdtar", :bsdtar),
    ExecutableProduct("bsdunzip", :bsdunzip),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("acl_jll"; compat="2.3.3", platforms=filter(Sys.islinux, platforms)),
    Dependency("Attr_jll"; compat="2.5.3", platforms=filter(Sys.islinux, platforms)),
    Dependency("Bzip2_jll"; compat="1.0.9"),
    Dependency("Expat_jll"; compat="2.6.5"),
    Dependency("Libiconv_jll"; compat="1.18.0"),
    Dependency("Lz4_jll"; compat="1.10.1"),
    Dependency("OpenSSL_jll"; compat="3.0.16"),
    Dependency("XZ_jll"; compat="5.8.4"),
    Dependency("Zlib_jll"; compat="1.2.12"),
    Dependency("Zstd_jll"; compat="1.5.7"),
]

# Build the tarballs, and possibly a `build.jl` as well.
# We need GCC 5 for safe integer intrinsics.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"5")
