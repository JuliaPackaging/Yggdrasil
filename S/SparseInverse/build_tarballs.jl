using BinaryBuilder, Pkg

name = "SparseInverse"
version = v"0.1.1"

sources = [
    GitSource(
        "https://github.com/100110110101/SparseInverse.git",
        "6332d908a91a64cf814bfc8a5b39ae9fe58d0173";
        tag = "v$(version)",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/SparseInverse
make -j${nproc} install LIBDIR=${libdir} INCLUDEDIR=${includedir} DLEXT=${dlext}
install_license LICENSE
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libsparseinv", :libsparseinv),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat = "1.6")
