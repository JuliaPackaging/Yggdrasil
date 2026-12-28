# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using BinaryBuilderBase: get_addable_spec

name = "rsync"
version = v"3.5.3"

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://download.samba.org/pub/rsync/src/rsync-$(version).tar.gz",
                  "5e7bf581746e89bceb8f07ee0737e8e507ce8502a939354a24da1411c4dc8446"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/rsync-*

CONFIGURE_FLAGS=(--prefix=${prefix} --build=${MACHTYPE} --host=${target})
# prefer to use JLLs instead of included deps
CONFIGURE_FLAGS+=(--with-included-popt=no)
CONFIGURE_FLAGS+=(--with-included-zlib=no)
# disable iconv (compilation failure on MacOS, and no --with-iconv to point to iconv_jll)
CONFIGURE_FLAGS+=(--disable-iconv)
CONFIGURE_FLAGS+=(--disable-iconv-open)
# don't include debug symbols
CONFIGURE_FLAGS+=(--disable-debug)

# The default settings for `includedir`, `libdir`, and `bindir`
# contain an unexpanded `${prefix}`. This is not expanded in our `cc`
# wrapper. This means that dependencies are not found. (This may
# happen only on some architectures?)
./configure ${CONFIGURE_FLAGS[@]} includedir=${includedir} libdir=${libdir} bindir=${bindir}
make -j${nproc}
make install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
# We don't know how to link against OpenSSL (this should be fixable)
filter!(!Sys.iswindows, platforms)

# The products that we will ensure are always built
products = [
    ExecutableProduct("rsync", :rsync)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency(PackageSpec(name="Lz4_jll", uuid="5ced341a-0733-55b8-9ab6-a4889d929147"); compat="1.12.0"),
    Dependency(PackageSpec(name="OpenSSL_jll", uuid="458c3c95-2e84-50aa-8efc-19380b2a3a95"); compat="3.0.16"),
    Dependency(PackageSpec(name="Popt_jll", uuid="e80236cf-ab1d-5f5d-8534-1d1285fe49e8"); compat="1.19.0"),
    Dependency(PackageSpec(name="Zlib_jll", uuid="83775a58-1f1d-513f-b197-d71354ab007a"); compat="1.2.12"),
    Dependency(PackageSpec(name="Zstd_jll", uuid="3161d3a3-bdf6-5164-811a-617609db77b4"); compat="1.5.7"),
    Dependency(PackageSpec(name="xxHash_jll", uuid="5fdcd639-92d1-5a06-bf6b-28f2061df1a9")),
    Dependency("libidn2_jll"; compat="2.3.8"),
]

# Build the tarballs, and possibly a `build.jl` as well.
# Note: On x86_64, Lz4_jll, Zstd_jll, and Libiconv_jll (via libidn2_jll) need `memcpy@GLIBC_2.14`.
# GCC 4.8 links against glibc 2.12, we need at least GCC 5 to have glibc 2.17.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"5")
