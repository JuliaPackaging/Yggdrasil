using BinaryBuilder, Pkg

name = "Geogram"
version = v"1.9.9"

# The release tarball, unlike a GitSource, includes upstream's git submodules
sources = [
    ArchiveSource("https://github.com/BrunoLevy/geogram/releases/download/v$(version)/geogram_$(version).tar.gz",
                  "65402f3ce4b40efab178874c4ec1a8852f0ca1ab4567d72000d53efcaff52214"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/geogram_*
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/constexpr-rounding-math.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/libf2c-musl.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/mingw-ssize_t.patch
# Old glibc defines PRIu64 in C++ only with __STDC_FORMAT_MACROS
export CXXFLAGS="-D__STDC_FORMAT_MACROS"
CMAKE_ARGS=()
if [[ "${target}" == aarch64-apple-* ]]; then
    # Upstream picks its Intel macOS configuration (-msse3) from the build host's CPU, not the target's
    CMAKE_ARGS+=(-DVORPALINE_PLATFORM=Darwin-aarch64-clang-dynamic)
fi
# VORPALINE_BUILD_DYNAMIC: upstream's Windows (Win64-gcc) configuration otherwise builds static libraries
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DGEOGRAM_LIB_ONLY=ON \
    -DGEOGRAM_WITH_GRAPHICS=OFF \
    -DGEOGRAM_WITH_EXPLORAGRAM=OFF \
    -DVORPALINE_BUILD_DYNAMIC=ON \
    "${CMAKE_ARGS[@]}"
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE
# Licences of the third-party code bundled in libgeogram and libgeogram_num_3rdparty.
# Where a project has no licence file, its README or a header holds the licence text.
for f in geogram/third_party/HLBFGS/README.txt \
         geogram/third_party/PoissonRecon/LICENSE.txt \
         geogram/third_party/amgcl/LICENSE.md \
         geogram/third_party/libMeshb/LICENSE.txt \
         geogram/third_party/lua/lua.h \
         geogram/third_party/rply/LICENSE \
         geogram/third_party/tetgen/README.txt \
         geogram/third_party/triangle/README \
         geogram/third_party/xatlas/xatlas.h \
         geogram/third_party/zlib/LICENSE \
         third_party/numerics/ARPACK/LICENSE \
         third_party/numerics/ARPACK_UTIL/LICENSE \
         third_party/numerics/CBLAS/COPYING \
         third_party/numerics/CLAPACK/COPYING \
         third_party/numerics/SUPERLU/License.txt; do
    install -Dvm 644 src/lib/${f} ${prefix}/share/licenses/Geogram/$(basename $(dirname ${f}))
done
"""

platforms = expand_cxxstring_abis(supported_platforms())
# Geogram's CMake has no FreeBSD platform configuration (VORPALINE_PLATFORM)
filter!(!Sys.isfreebsd, platforms)

products = [
    LibraryProduct("libgeogram", :libgeogram),
    LibraryProduct("libgeogram_num_3rdparty", :libgeogram_num_3rdparty),
]

dependencies = [
    # libgomp: upstream enables OpenMP with GCC, but not with Clang on macOS.
    # 0.3.6 is the version Julia 1.6 ships.
    Dependency("CompilerSupportLibraries_jll"; compat="0.3.6 - 1", platforms=filter(!Sys.isapple, platforms)),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               # C++17 with std::filesystem, which GCC 8 has only in a separate libstdc++fs
               julia_compat="1.6", preferred_gcc_version=v"9")
