# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "GTPSA"
version = v"2.0.0"

# Collection of sources required to complete build
sources = [
    # The GTPSA library of MAD-NG, with a CMake build and the changes needed for Julia
    GitSource("https://github.com/mattsignorelli/gtpsa.git", "54c3cb740a2da92817ab9dd531bdec6fdd472bae")
]

# Bash recipe for building across all platforms
# GCC >=11 is necessary because the source code uses the two-argument version
# of the attribute malloc, see https://github.com/mattsignorelli/gtpsa/blob/394a20847b869a842c6a89f2af1a889c3a1c2813/code/mad_mem.h#L73-L75 (also unsupported by clang)
# Furthermore, GCC >= 12.1 is also required because 11.1.0 throws an internal compiler error
# when trying to compile GTPSA_jll  >= v1.6.1
script = raw"""
cd $WORKSPACE/srcdir/gtpsa
cmake -B $WORKSPACE/build -S . -DCMAKE_INSTALL_PREFIX=$prefix -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN%.*}_gcc.cmake -DCMAKE_BUILD_TYPE=Release -DGTPSA_LBT=ON
cmake --build $WORKSPACE/build --parallel ${nproc}
cmake --install $WORKSPACE/build
"""

# These are the platforms we will build for by default, unless further
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libgtpsa", :GTPSA)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency(PackageSpec(name="libblastrampoline_jll", uuid="8e850b90-86db-534c-a0d3-1478176c7d93"); compat="5.4.0"),
    # For libgomp, also on macOS and FreeBSD: the source needs GCC on every platform (see above).
    # Julia 1.10.0 ships 1.0.5; 1.1.2 is the oldest version with aarch64 FreeBSD and riscv64
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll", uuid="e66e0078-7015-5450-92f7-15fbd957f2ae"), v"1.1.2"; compat="1.0.5")
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.10", preferred_gcc_version = v"12.1.0")
