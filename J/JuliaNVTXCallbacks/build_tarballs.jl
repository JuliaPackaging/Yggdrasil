using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch, os

name = "JuliaNVTXCallbacks"
version = v"0.2.2"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/NVIDIA/NVTX",
              "4f37e799ccc6b70c39979b53a4c24488ee3fe0ae"), # v3.2.2
    GitSource("https://github.com/simonbyrne/NVTX.jl",
              "f562b128d79b56c6ea1b89e21a38c83d59c1e0a6"),          
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/NVTX.jl/deps
mkdir -p ${libdir}
${CC} -std=c99 -O2 -fPIC -shared -I${WORKSPACE}/srcdir/NVTX/c/include -o ${libdir}/libjulia_nvtx_callbacks.${dlext} callbacks.c 
install_license /usr/share/licenses/MIT
"""

# CUDA platforms
platforms = [Platform("x86_64", "linux"),
             Platform("powerpc64le", "linux"),
             Platform("aarch64", "linux"),
             Platform("x86_64", "windows")]


# The products that we will ensure are always built
products = [
    LibraryProduct("libjulia_nvtx_callbacks", :libjulia_nvtx_callbacks),
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.6")
