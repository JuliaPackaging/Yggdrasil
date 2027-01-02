using BinaryBuilder, Pkg

name = "SparseInverse"
version = v"0.1.2"

sources = [
    GitSource(
        "https://github.com/100110110101/SparseInverse.git",
        "748e4aabacf6422f263d9b7e421fb5065d86bfcd";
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
