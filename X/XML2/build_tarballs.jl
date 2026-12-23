using BinaryBuilder2

name = "XML2"
version = v"2.15.4"

sources = [
    ArchiveSource("https://download.gnome.org/sources/libxml2/$(version.major).$(version.minor)/libxml2-$(version).tar.xz",
                  "98087fd181d9070724f3fbc65c7377db03038eb92bd882374daff44940138821"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/libxml2-*

# Schematron is off by default since libxml2 2.15, but distribution and conda
# builds of the same soname (libxml2.so.16) export it, and code built against
# them (e.g. lxml) fails to load when this library is already in the process.
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} \
    --without-python \
    --with-schematron \
    --disable-static \
    --with-zlib=${prefix} \
    --with-iconv=${prefix}
make -j${nproc}
make install
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libxml2", :libxml2),
    ExecutableProduct("xmlcatalog", :xmlcatalog),
    ExecutableProduct("xmllint", :xmllint),
]

# Versions built by BinaryBuilder2 (its audit can't resolve the libraries of JLLs
# built by BinaryBuilder 1), the first with x86_64-apple-darwin14 artifacts
target_dependencies = [
    JLLSource("Zlib_jll"; version=v"1.4.3"),
    JLLSource("Libiconv_jll"; version=v"1.18.2"),
]

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    target_dependencies,
    julia_compat = "1.6",
)
