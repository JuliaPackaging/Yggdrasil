using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "ulm_lam"
version = v"0.1.0"
llvm_version = v"23.1.4"

sources = [
    GitSource("https://github.com/michael-lehn/ulm-lam.git",
              "fb4f7d982cd4574bb3d9d56a9f6ddc25254cc5b2"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/ulm-lam

# mlir-tblgen runs on the build machine: the host's LLVM_full_jll installs
# its tools in tools/, not bin/
TBLGEN=${host_prefix}/tools/mlir-tblgen

FLAGS=()
if [[ "${target}" == *-mingw* ]]; then
    # the same template statics of MLIR (TypeID ids) in our objects and in
    # MLIR's static libraries, in COMDAT sections GNU ld does not merge
    # (.bss$ vs .data$): identical definitions, one is kept
    FLAGS+=(-DCMAKE_EXE_LINKER_FLAGS=-Wl,--allow-multiple-definition)
fi
if [[ "${target}" == *freebsd* ]]; then
    # Zlib_jll's libz, not the base system's libz.so.6 from the sysroot
    FLAGS+=(-DZLIB_LIBRARY=${libdir}/libz.${dlext} -DZLIB_INCLUDE_DIR=${includedir})
fi

cmake -B build -S . -GNinja \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_CROSSCOMPILING=ON \
    -DLLVM_DIR=${prefix}/lib/cmake/llvm \
    -DMLIR_DIR=${prefix}/lib/cmake/mlir \
    -DLLVM_ENABLE_ASSERTIONS=OFF \
    -DULM_LAM_STATIC_LLVM=ON \
    -DULM_LAM_TABLEGEN=${TBLGEN} \
    "${FLAGS[@]}"
ninja -C build -j${nproc}
ninja -C build install
install_license LICENSE
"""

# the static LLVM libraries use aligned operator new/delete (macOS 10.14);
# the 11.0 SDK as LLVM_full_jll uses on x86_64 macOS
sources, script = require_macos_sdk("11.0", sources, script; deployment_target="10.14")

# LLVM_full_jll is built for these; 32-bit is not worth it for a compiler
# whose output calls BLAS (Basic Linear Algebra Subprograms) on large matrices
platforms = supported_platforms()
filter!(p -> nbits(p) == 64, platforms)
platforms = expand_cxxstring_abis(platforms)

products = [
    ExecutableProduct("ulm-lam", :ulm_lam),
    FileProduct("include/ulm_lam/cblas_backend.h", :cblas_backend_h),
]

dependencies = [
    # headers, static libraries and CMake files of LLVM and MLIR (only at
    # build time: everything is linked statically)
    # (the version as a string, as in P/pocl: a VersionNumber does not
    # match the registered 23.1.4+1)
    BuildDependency(PackageSpec(name="LLVM_full_jll", version=string(llvm_version))),
    # mlir-tblgen for the build machine
    HostBuildDependency(PackageSpec(name="LLVM_full_jll", version=string(llvm_version))),
    # LLVMSupport compresses with zlib and zstd
    # (built against Zlib 1.3.1, the first with riscv64 and aarch64 FreeBSD;
    # the compat admits the Zlib 1.2.13 of Julia 1.10)
    Dependency(PackageSpec(name="Zlib_jll", version="1.3.1"); compat="1.2.13"),
    Dependency("Zstd_jll"; compat="1.5.7"),
    # the executable links libgcc_s
    Dependency("CompilerSupportLibraries_jll"; platforms=filter(Sys.islinux, platforms)),
]

# GCC 10: the C++ standard library LLVM_full_jll 23 was built with
build_tarballs(ARGS, name, version, sources, script, platforms, products,
               dependencies; julia_compat="1.10", preferred_gcc_version=v"10")
