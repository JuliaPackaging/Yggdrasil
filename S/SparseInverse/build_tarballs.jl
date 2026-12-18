using BinaryBuilder, Pkg

name = "SparseInverse"
version = v"0.1.0"

sources = [
    GitSource(
        "https://github.com/100110110101/SparseInverse.git",
        "e12327b6f54143e990160a7372bb0f39cca6f2d3";
        tag = "v0.1.0",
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
