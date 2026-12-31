using BinaryBuilder, Pkg

version = v"2.0.0"

sources = [
    GitSource("https://github.com/libgit2/libgit2.git", "b12839275d3de04acc82014fd689c507afd8d416"; tag="v$(version)"),
]

include("../common.jl")

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_llvm_version=llvm_version)
