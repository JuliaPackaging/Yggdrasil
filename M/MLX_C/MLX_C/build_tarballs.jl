# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "MLX_C"
version = v"0.8.0"

include(joinpath(@__DIR__, "..", "common.jl"))

platforms = supported_platforms()
platforms = expand_cxxstring_abis(platforms)

dependencies = [
    Dependency("MLX_jll"; compat="=0.32.4"), # MLX has no stable C++ ABI, and MLX C pins its MLX version
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
    julia_compat="1.9",
    preferred_gcc_version=v"11", # v11: MLX is built with GCC 11
)
