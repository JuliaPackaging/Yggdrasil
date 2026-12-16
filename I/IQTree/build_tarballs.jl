# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "IQTree"
version = v"3.1.4"

# lsd2 and cmaple are submodules, at the commits the release pins
sources = [
    GitSource("https://github.com/iqtree/iqtree3.git",
              "63c330d90dd02241dbbbaf1e9f9e9cc6dadbd1de"; tag="v$(version)"),
    GitSource("https://github.com/tothuhien/lsd2.git",
              "c61110f3a4fa05325b45c97b2134792ff9d55d4c"),
    GitSource("https://github.com/trongnhanuit/cmaple.git",
              "3d45b1ab68e2d68a2825bf17a531e22200578cd6"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/iqtree3

rm -rfv lsd2 cmaple
mv -v ../lsd2 lsd2
mv -v ../cmaple cmaple

atomic_patch -p1 ${WORKSPACE}/srcdir/patches/openmp-find-package.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/respect-cross-compile-osx-arch.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/mingw-cross-compile.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/cmaple-openmp-find-package.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/cmaple-disable-lto.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/cmaple-optional-testing.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/cmaple-no-forced-avx.patch

# Strip forced -march/-mcpu flags from upstream CMakeLists
find . -name CMakeLists.txt -exec sed -i -e 's/-march=[[:alnum:]_.+-]*//g' -e 's/-mcpu=[[:alnum:]_.+-]*//g' {} +

# Force dynamic Zlib_jll; upstream prepends .a to CMAKE_FIND_LIBRARY_SUFFIXES on macOS/Windows
if [[ ${target} == *-mingw* ]]; then
    ZLIB_LIB=${prefix}/lib/libz.dll.a
else
    ZLIB_LIB=${libdir}/libz.${dlext}
fi

cmake -B build \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DEIGEN3_INCLUDE_DIR=${includedir}/eigen3 \
    -DZLIB_LIBRARY=${ZLIB_LIB} \
    -DBUILD_TESTING=OFF

# Build only iqtree3; skips uninstalled decentTree and standalone cmaple binaries
cmake --build build --target iqtree3 --parallel ${nproc}
cmake --install build

# Drop Explorer double-click duplicate of iqtree3.exe
if [[ ${target} == *-mingw* ]]; then
    rm -v ${bindir}/iqtree3-click.exe
fi

# Drop example files upstream installs into the prefix root
rm -v ${prefix}/models.nex ${prefix}/example.phy ${prefix}/example.nex ${prefix}/example.cf

install_license LICENSE vectorclass/license.txt
for dir in cmaple lsd2 terraphast yaml-cpp; do
    install -Dvm 644 ${dir}/LICENSE ${prefix}/share/licenses/${SRC_NAME}/LICENSE-${dir}
done
"""

platforms = supported_platforms()
# Upstream CMakeLists.txt rejects 32-bit builds
filter!(p -> nbits(p) == 64, platforms)
# Upstream hardcodes -msse3/-mavx/-mfma on non-ARM targets, breaking ppc64le/riscv64
filter!(p -> arch(p) in ("x86_64", "aarch64"), platforms)
# Zlib_jll 1.2.13 (Julia 1.10 stdlib) has no aarch64-freebsd artifact
filter!(p -> !(arch(p) == "aarch64" && Sys.isfreebsd(p)), platforms)
platforms = expand_cxxstring_abis(platforms)

products = [
    ExecutableProduct("iqtree3", :iqtree3),
]

dependencies = [
    BuildDependency("Eigen_jll"),
    # Only Boost's headers are used
    BuildDependency("boost_jll"),
    Dependency("Zlib_jll"; compat="1.2.13"),
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5", platforms=filter(!Sys.isbsd, platforms)),
    # Clang emits __kmpc_dispatch_deinit, which libomp provides from 19 on
    Dependency("LLVMOpenMP_jll"; compat="19.1.7 - 23", platforms=filter(Sys.isbsd, platforms)),
]

# Upstream CMakeLists.txt enforces GCC >= 9
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"9")
