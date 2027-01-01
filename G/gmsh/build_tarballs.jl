# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "gmsh"
version = v"5.0.0"
ygg_version = v"5.0.1" # Different from the upstream version because the OCCT_jll compat bound changed

# Collection of sources required to build Gmsh
sources = [
    ArchiveSource("https://gmsh.info/src/gmsh-$(version)-source.tgz",
                  "53c52947240ef56edd82ca568f82345a0b4b7814e6090bb473233dab32b56851"),
    DirectorySource("./bundled")
    ]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/gmsh-*
if [[ "${target}" == *-mingw* ]]; then
    # Public dllexport declarations suppress MinGW's automatic private API exports.
    GMSH_SHARED_FLAGS="-DCMAKE_SHARED_LINKER_FLAGS=-Wl,--export-all-symbols"
elif [[ "${target}" == *-freebsd* ]]; then
    GMSH_SHARED_FLAGS="-DCMAKE_SHARED_LINKER_FLAGS=-pthread"
fi
if [[ "${target}" == *-musl* ]]; then
    MTMETIS_FLAGS="-DENABLE_MTMETIS=0"
fi

atomic_patch -p1 "${WORKSPACE}/srcdir/patches/windows-near-far.patch"

atomic_patch -p1 "${WORKSPACE}/srcdir/patches/CMakeLists.txt.patch"

atomic_patch -p1 "${WORKSPACE}/srcdir/patches/split-edge-two-faces.patch"

mkdir build
cd build
# GetDP needs Gmsh's private headers and symbols.
cmake .. \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DGMSH_RELEASE=1 \
    -DENABLE_BUILD_DYNAMIC=1 \
    -DENABLE_PRIVATE_API=1 \
    -DENABLE_FLTK=0 \
    -DENABLE_TESTS=0 \
    -DDEFAULT=1 \
    ${GMSH_SHARED_FLAGS} \
    ${MTMETIS_FLAGS}
make -j${nproc}
make install
sed -i \
  -e 's/^\(import Libdl\)/#\1/g' \
  -e 's/^\(const lib.*\)/#\1/g' \
  -e 's/^\(module gmsh\)$/\1\nusing gmsh_jll: libgmsh\nconst lib = libgmsh/g' \
  ${prefix}/lib/gmsh.jl
install_license ../LICENSE.txt
"""

sources, script = require_macos_sdk("10.15", sources, script)

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct(["libgmsh", "gmsh"], :libgmsh),
    ExecutableProduct("gmsh", :gmsh),
    FileProduct("lib/gmsh.jl", :gmsh_api)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("CompilerSupportLibraries_jll"; platforms=filter(!Sys.isbsd, platforms)),
    Dependency("FreeType2_jll"; compat="2.13.4"),
    Dependency("LLVMOpenMP_jll"; compat="19.1.7 - 23", platforms=filter(Sys.isbsd, platforms)),
    Dependency("MMG_jll"; compat="5.8.0"),
    Dependency("OCCT_jll"; compat="~8.0.2"),
    Dependency("Zlib_jll")
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, ygg_version, sources, script, platforms, products, dependencies; julia_compat="1.10", preferred_gcc_version=v"9")
