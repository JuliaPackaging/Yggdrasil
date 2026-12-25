using BinaryBuilder2

src_name = "Lz4"
src_version = v"1.12.0"

sources = [
    GitSource("https://github.com/lz4/lz4.git", "36f36d0f3e59668936da3d2b3a48e85cd1613062"; tag="v$(src_version)"),
]

script = raw"""
cd $WORKSPACE/srcdir/lz4
# old glibc on aarch64 hides st_mtim under _POSIX_C_SOURCE
export CPPFLAGS="-D_DEFAULT_SOURCE"
# See <https://github.com/lz4/lz4/issues/1474>
if [[ "${target}" == *86*-linux-gnu ]]; then
    # clock_gettime needs librt with the old glibc on x86 linux
    export LDFLAGS="-lrt"
fi
make -j${nproc} CFLAGS="-O3 -fPIC"
make install
if [[ "${target}" == *-mingw* ]]; then
    mkdir -p "${prefix}/lib"
    #TODO mv "${libdir}/liblz4.a" "${prefix}/lib/."
    mv "${libdir}/liblz4.dll.a" "${prefix}/lib/."
fi
"""

platforms = supported_platforms()

products = [
    LibraryProduct(["liblz4", "msys-lz4"], :liblz4),
    ExecutableProduct("lz4", :lz4),
    ExecutableProduct("lz4c", :lz4c),
    ExecutableProduct("lz4cat", :lz4cat),
    ExecutableProduct("unlz4", :unlz4),
]

build_tarballs(;
    src_name,
    src_version,
    sources,
    script,
    platforms,
    products,
    julia_compat = "1.6",
)
