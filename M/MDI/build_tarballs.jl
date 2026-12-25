using BinaryBuilder, Pkg

name = "MDI"
version = v"1.4.40"

sources = [
    GitSource("https://github.com/MolSSI-MDI/MDI_Library.git",
              "3d0b72b8e191d95291a2daead20e588f21980471"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/MDI_Library
# Build the C API with native plugins and no Python, Fortran, or MPI dependencies.
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=ON \
    -DMDI_CXX=OFF \
    -DMDI_Fortran=OFF \
    -DMDI_Python=OFF \
    -DMDI_Python_PLUGINS=OFF \
    -DMDI_USE_MPI=OFF
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libmdi", :libmdi),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")
