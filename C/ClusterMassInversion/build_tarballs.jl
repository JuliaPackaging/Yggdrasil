using BinaryBuilder

name = "ClusterMassInversion"
version = v"0.1.0"

sources = [
    GitSource("https://github.com/Biglup/cluster-mass-inversion.git",
              "faad8676a5d13b00ba0dda977a871bdacf624198"; tag="v$(version)"),
]

script = raw"""
cd "${WORKSPACE}/srcdir/cluster-mass-inversion"
cmake -B build \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DCMAKE_TOOLCHAIN_FILE="${CMAKE_TARGET_TOOLCHAIN}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=ON
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE NOTICE
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libcmi", :libcmi),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")
