using BinaryBuilder, Pkg

name = "FEBio"
version_string = "4.13"
version = VersionNumber(version_string)

sources = [
    GitSource("https://github.com/febiosoftware/FEBio.git",
              "32ae206ff4881dfb54f62296cd1558e58ed9fcc6";
              tag="v$(version_string)"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/FEBio
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/missing-includes.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/mingw-cmake.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/mingw-header-case.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/mingw-max-macro.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/mingw-getprocaddress.patch
# Upstream compiles with -fopenmp but doesn't link with it, which leaves the OpenMP
# symbols undefined in the Windows DLLs and the FreeBSD shared libraries
export LDFLAGS="-fopenmp"
# USE_STATIC_STDLIBS (Linux and FreeBSD only): upstream otherwise links libstdc++ statically
# USE_ZLIB: upstream otherwise links the system zlib, but only on macOS
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DUSE_STATIC_STDLIBS=OFF \
    -DSET_DEVCOMMIT=OFF \
    -DUSE_ZLIB=OFF
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE
"""

platforms = expand_cxxstring_abis(supported_platforms())

products = [
    ExecutableProduct("febio4", :febio4),
    LibraryProduct("libfeamr", :libfeamr),
    LibraryProduct("libfebiofluid", :libfebiofluid),
    LibraryProduct("libfebiolib", :libfebiolib),
    LibraryProduct("libfebiomech", :libfebiomech),
    LibraryProduct("libfebiomix", :libfebiomix),
    LibraryProduct("libfebioopt", :libfebioopt),
    LibraryProduct("libfebioplot", :libfebioplot),
    LibraryProduct("libfebiorve", :libfebiorve),
    LibraryProduct("libfebioxml", :libfebioxml),
    LibraryProduct("libfecore", :libfecore),
    LibraryProduct("libfeimglib", :libfeimglib),
    LibraryProduct("libnumcore", :libnumcore),
]

dependencies = [
    # libgomp for OpenMP with GCC, and libgcc_s, which Clang on FreeBSD also links;
    # 0.3.6 is the version Julia 1.6 ships
    Dependency("CompilerSupportLibraries_jll"; compat="0.3.6 - 1", platforms=filter(!Sys.isapple, platforms)),
    # OpenMP: libomp with Clang; Clang 19 and later emit __kmpc_dispatch_deinit, which libomp before 19 lacks
    Dependency("LLVMOpenMP_jll"; compat="19.1.7 - 23", platforms=filter(Sys.isbsd, platforms)),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               # C++17 with std::filesystem, which GCC 8 has only in a separate libstdc++fs
               julia_compat="1.6", preferred_gcc_version=v"9")
