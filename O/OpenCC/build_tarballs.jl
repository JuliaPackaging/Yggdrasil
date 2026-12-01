using BinaryBuilder

include(joinpath("..", "..", "platforms", "macos_sdks.jl"))

name = "OpenCC"
version = v"1.4.2"

sources = [
    GitSource("https://github.com/BYVoid/OpenCC.git",
              "025f371dc76b598d77384fbdab90c937471844d8"),  # tag: ver.1.4.2
]

script = raw"""
cd ${WORKSPACE}/srcdir/OpenCC

# Build host tools
mkdir -p host/build
cmake -S . -B host/build \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_HOST_TOOLCHAIN} \
    -DCMAKE_CROSSCOMPILING=OFF \
    -DCMAKE_INSTALL_PREFIX=./host
cmake --build host/build --target install

# Then build for the target
mkdir build
cmake -S . -B build \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DOPENCC_DICT_EXECUTABLE=./host/usr/bin/opencc_dict \
    -DOPENCC_CLI_EXECUTABLE=./host/usr/bin/opencc \
    -DOPENCC_CAN_RUN_TARGET_TOOLS=False
cmake --build build --target install
"""

sources, script = require_macos_sdk("10.15", sources, script)

platforms = filter(p -> cxxstring_abi(p) != "cxx03", expand_cxxstring_abis(supported_platforms()))

products = [
    ExecutableProduct("opencc", :opencc),
    LibraryProduct("libopencc", :libopencc),
]

dependencies = []

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"9")
