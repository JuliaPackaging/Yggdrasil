using BinaryBuilder, Pkg

name = "PDAQP"
version = v"1.0.0"

# DAQP is compiled into the library, since PDAQP uses its internal structs and hence requires an exact version
# (PDAQP_DAQP_VERSION in CMakeLists.txt)
sources = [
    GitSource("https://github.com/darnstrom/pdaqp.git", "23c54023421ad6b978747ec3ca3655166d540328"; tag="v$(version)"),
    GitSource("https://github.com/darnstrom/daqp.git", "08b456a40387969999c977dc51a6b4cbf4569deb"; tag="v0.12.1"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/pdaqp
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DDAQP_SOURCE_DIR=${WORKSPACE}/srcdir/daqp
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE
install -Dvm 644 ../daqp/LICENSE ${prefix}/share/licenses/PDAQP/LICENSE-DAQP
"""

platforms = expand_cxxstring_abis(supported_platforms())

products = [
    LibraryProduct("libpdaqp", :libpdaqp),
]

dependencies = [
    Dependency("CompilerSupportLibraries_jll"; compat="0.5, 1"),
]

# C++17 requires GCC 7
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"7")
