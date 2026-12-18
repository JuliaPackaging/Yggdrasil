# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "Avro"
version = v"1.11.5"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/apache/avro.git",
              "257db287e4cf3f3831013780e709226d4aa188d9";
              tag="release-$(version)"),
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/avro/lang/c/
atomic_patch -p3 ${WORKSPACE}/srcdir/patches/avro-windows.patch
atomic_patch -p3 ${WORKSPACE}/srcdir/patches/avro-examples.patch
cmake -B build \
      -DCMAKE_INSTALL_PREFIX=${prefix} \
      -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
      -DCMAKE_BUILD_TYPE=Release \
      -DTHREADSAFE=true \
      -DBUILD_TESTING=OFF
cmake --build build --parallel ${nproc}
cmake --install build

# Delete static library
rm ${prefix}/lib/libavro.a
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
# On riscv64 configure finds no jansson in the prefix at this Jansson_jll bound and
# stops with "libjansson >=2.3 not found"; lift once the bound is a release that ships riscv64
filter!(p -> arch(p) != "riscv64", platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libavro", :libavro)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency(PackageSpec(name="Jansson_jll", uuid="83cbd138-b029-500a-bd82-26ec0fbaa0df"); compat="2.14.0"),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.6")
