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
make build
make install
"""

sources, script = require_macos_sdk("10.15", sources, script)

platforms = supported_platforms()

products = [
    ExecutableProduct("opencc", :opencc),
    LibraryProduct("libopencc", :libopencc),
]

dependencies = []

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"9")
