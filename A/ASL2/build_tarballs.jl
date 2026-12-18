# solvers2.tgz is the multithreaded variant of the AMPL Solver Library, in
# which evaluations operate on a given EvalWorkspace, so that distinct
# workspaces may evaluate concurrently from different threads.

using BinaryBuilder

name = "ASL2"
version = v"2026.11.11"

# Sources required to build ASL2.
sources = [
    GitSource("https://github.com/ampl/asl",
              "c5d665d4ce9d0ad27f67324a897850da97134a6d")
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/asl

# file_kind() uses the raw S_IFDIR/S_IFREG constants, which FreeBSD gates behind
#     __XSI_VISIBLE; use the always-defined POSIX S_ISDIR/S_ISREG macros instead
#     (also fixes a latent bug: the raw test doesn't mask S_IFMT)
sed -i 's/sb\.st_mode & S_IFDIR/S_ISDIR(sb.st_mode)/; s/sb\.st_mode & S_IFREG/S_ISREG(sb.st_mode)/' \
    src/solvers/funcadd1.c src/solvers2/funcadd1.c

cmake -S . -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=ON \
    -DBUILD_ASL_LIB=OFF \
    -DBUILD_ASL2_LIB=ON
cmake --build build --parallel
cmake --install build
install_license LICENSE
"""

platforms = supported_platforms()

# The products that we will ensure are always built.
# The library is named libasl2 so that ASL_jll and ASL2_jll can coexist in
# the same process; the asl_* entry points keep their names, since each JLL
# resolves symbols within its own library handle.
products = [
    LibraryProduct("libasl2", :libasl2)
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]

# Build the tarballs
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies, julia_compat = "1.6")
