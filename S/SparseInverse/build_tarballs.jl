using BinaryBuilder, Pkg

name = "SparseInverse"
version = v"0.1.0"

sources = [
    GitSource(
        "https://github.com/100110110101/SparseInverse.git",
        "9b72320941dceff76a0ddea8fcbe3f41cc160b46",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir

SRC_DIR="${WORKSPACE}/srcdir/SparseInverse"
BUILD_DIR="${WORKSPACE}/srcdir/build_sparseinv"

mkdir -p "${BUILD_DIR}" "${libdir}" "${includedir}"

cp "${SRC_DIR}/sparseinv.h" "${BUILD_DIR}/sparseinv.h"
cp "${SRC_DIR}/sparseinv_sym.c" "${BUILD_DIR}/sparseinv_sym.c"
cp "${SRC_DIR}/sparseinv_asym.c" "${BUILD_DIR}/sparseinv_asym.c"
cp "${SRC_DIR}/sparseinv_block.c" "${BUILD_DIR}/sparseinv_block.c"


cd "${BUILD_DIR}"

gcc -O2 -std=c11 -Wall -Wextra -Wpedantic -fPIC -I. -shared \
    sparseinv_sym.c sparseinv_asym.c sparseinv_block.c -lm \
    -o "${libdir}/libsparseinv.${dlext}"

cp "${BUILD_DIR}/sparseinv.h" "${includedir}/sparseinv.h"
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libsparseinv", :libsparseinv),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat = "1.6")
