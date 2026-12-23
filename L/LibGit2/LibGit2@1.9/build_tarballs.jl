using BinaryBuilder, Pkg

version = v"1.9.8"

sources = [
    GitSource("https://github.com/libgit2/libgit2.git", "22ebbe6b04048de51b74d4735de48503f9f3a7b6"; tag="v$(version)"),
]

include("../common.jl")

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_llvm_version=llvm_version)
