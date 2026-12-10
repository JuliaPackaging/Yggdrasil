using BinaryBuilder

name = "PrimalSolver"
version = v"0.1.8"

sources = [
    GitSource("https://github.com/c-vision/Primal.git",
              "1c689aa9ce042eb4321564aa2cb0d039ef45665b";
              tag="v$(version)"),
]

# Use the upstream shared target so every solver translation unit is included.
script = raw"""
cd ${WORKSPACE}/srcdir/Primal
make CC="${CC}" SHLIBEXT="${dlext}" shared
install -Dvm 755 "out/libprimal.${dlext}" "${libdir}/libprimal.${dlext}"
install -Dvm 644 primal.h "${includedir}/primal.h"
install_license LICENSE
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libprimal", :libprimal),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")
