using BinaryBuilder2

name = "nghttp3"
version = v"1.20.0"

sources = [
    # The release archive includes the git submodules and a generated configure script
    ArchiveSource("https://github.com/ngtcp2/nghttp3/releases/download/v$(version)/nghttp3-$(version).tar.xz",
                  "f1a1e398cf4351e9f9949165cb8e5051888762e1c69dc0b0d47deb348d1d7864"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/nghttp3-*
./configure --prefix=${prefix} --host=${target} --build=${MACHTYPE} --enable-lib-only
make -j${nproc}
make install
install_license COPYING
install -Dvm 644 lib/sfparse/COPYING ${prefix}/share/licenses/nghttp3/sfparse-COPYING
"""

# BinaryBuilder2's clang comes with the msan runtime.
platforms = supported_platforms()
push!(platforms, Platform("x86_64", "linux"; sanitize="memory"))

products = [
    LibraryProduct("libnghttp3", :libnghttp3),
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
