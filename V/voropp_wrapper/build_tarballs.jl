# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "voropp_wrapper"
version = v"0.3.1"

# Collection of sources required to complete the build
sources = [
    # Voro++ has no Yggdrasil recipe of its own and the wrapper links it
    # statically.  Its only tag, v0.4.6, predates the CMake build system, so
    # pin the last commit of master instead.
    GitSource("https://github.com/chr1shr/voro.git",
              "2cb6cefc690be1c653bfb8e65559ee8441c0b21f"),
    GitSource("https://github.com/vvpisarev/voropp-cxxwrap-julia.git",
              "46e091411b40a2de2b0ef81a53f337648af30180";
              tag="v$(version)"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/voro
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_BUILD_TYPE=Release \
    -DVORO_BUILD_EXAMPLES=OFF \
    -DVORO_BUILD_CMD_LINE=OFF \
    -DVORO_ENABLE_DOXYGEN=OFF
cmake --build build --parallel ${nproc}
cmake --install build
install -Dvm 644 LICENSE ${prefix}/share/licenses/voro/LICENSE

cd ${WORKSPACE}/srcdir/voropp-cxxwrap-julia
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_FIND_ROOT_PATH=${prefix} \
    -DJulia_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel ${nproc}
cmake --install build
install_license ${WORKSPACE}/srcdir/voropp-cxxwrap-julia/LICENSE
"""

include("../../L/libjulia/common.jl")

platforms = vcat(libjulia_platforms.(julia_versions)...)
platforms = expand_cxxstring_abis(platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libvoro++wrap", :libvoropp_wrap),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    BuildDependency(PackageSpec(; name="libjulia_jll", version="1.11.6")),
    Dependency("libcxxwrap_julia_jll"; compat="0.14.14"),
]

@assert libjulia_min_julia_version <= v"1.10.0"

# The JlCxx CMake target requires C++20, which GCC supports from version 8.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
    julia_compat=libjulia_julia_compat(julia_versions),
    preferred_gcc_version=v"8")
