# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "mlir_aie"
version = v"1.5.0"

# mlir-aie pins a commit of the ROCm llvm-project fork rather than tracking a
# release (utils/clone-llvm.sh), and that LLVM calls itself 24.0.0-dev, so no
# LLVM_full_jll matches it. MLIR's C++ API is not stable between releases, and
# mlir-aie uses plenty of it, so the pinned commit is built here rather than
# substituting whichever LLVM Yggdrasil happens to carry. This follows
# C/CUDA/CUDA_Tile, which has the same problem.
sources = [
    GitSource(
        "https://github.com/Xilinx/mlir-aie.git",
        "a08e3aba76a1232724acee81e4436e57110f695f";
        tag = "v$(version)",
    ),
    GitSource(
        "https://github.com/ROCm/llvm-project.git",
        "22f299a62c1e91f23bef9aad84e4ff23ea5a393b",   # see utils/clone-llvm.sh
    ),
    DirectorySource("./bundled"),
]

script = raw"""
# Remove the old system CMake so that the modern HostBuildDependency version takes precedence
apk del cmake

# Phase 1: LLVM + MLIR, as mlir-aie configures it (utils/build-llvm.sh)
#
# Only x86_64-linux-gnu is built, and the builder is x86_64-linux-gnu, so the
# tablegen binaries this produces run here and no native bootstrap is needed. Adding
# a platform means adding a bootstrap phase first, the way C/CUDA/CUDA_Tile does:
# tablegen has to execute during the mlir-aie build.
cd ${WORKSPACE}/srcdir/llvm-project

CMAKE_FLAGS=()
CMAKE_FLAGS+=(-DCMAKE_INSTALL_PREFIX=${WORKSPACE}/srcdir/llvm-install)
CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN})
CMAKE_FLAGS+=(-DCMAKE_BUILD_TYPE=Release)
CMAKE_FLAGS+=(-DLLVM_ENABLE_PROJECTS=mlir)
CMAKE_FLAGS+=(-DLLVM_TARGETS_TO_BUILD=host)
CMAKE_FLAGS+=(-DLLVM_BUILD_EXAMPLES=OFF)
CMAKE_FLAGS+=(-DLLVM_INCLUDE_EXAMPLES=OFF)
CMAKE_FLAGS+=(-DLLVM_INCLUDE_TESTS=OFF)
CMAKE_FLAGS+=(-DLLVM_INCLUDE_BENCHMARKS=OFF)
CMAKE_FLAGS+=(-DLLVM_ENABLE_OCAMLDOC=OFF)
CMAKE_FLAGS+=(-DLLVM_ENABLE_BINDINGS=OFF)
CMAKE_FLAGS+=(-DLLVM_OPTIMIZED_TABLEGEN=OFF)
# mlir-aie is built with RTTI, so MLIR has to be too or the link fails.
CMAKE_FLAGS+=(-DLLVM_ENABLE_RTTI=ON)
CMAKE_FLAGS+=(-DLLVM_INSTALL_UTILS=ON)
CMAKE_FLAGS+=(-DLLVM_ENABLE_ASSERTIONS=OFF)
CMAKE_FLAGS+=(-DMLIR_ENABLE_BINDINGS_PYTHON=OFF)
CMAKE_FLAGS+=(-DLLVM_ENABLE_ZSTD=OFF)
CMAKE_FLAGS+=(-DLLVM_ENABLE_LIBXML2=OFF)
# The host prefix carries a musl liblzma (a dependency of Python_jll) that neither
# the target build nor LLVM's native tablegen sub-build can load.
CMAKE_FLAGS+=(-DLLVM_ENABLE_LZMA=OFF)
CMAKE_FLAGS+=(-DCROSS_TOOLCHAIN_FLAGS_LLVM_NATIVE=-DLLVM_ENABLE_LZMA=OFF)

cmake -B build -S llvm -GNinja ${CMAKE_FLAGS[@]}
ninja -C build -j${nproc} install


# Phase 2: mlir-aie
cd ${WORKSPACE}/srcdir/mlir-aie

# Fetch third-party submodules (like bootgen) that GitSource ignores by default
git submodule update --init --recursive

# Fix permissions on Python generation scripts so the build system can execute them
chmod +x utils/*.py
chmod +x utils/*.sh

install_license LICENSE

# GCC 10 parses `uint64_t{*x}` inside this function template as a call to a binary
# `operator*`.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/gcc10-braced-optional-deref.patch

# Fixes for wrong results and failed lowerings on AIE2P, merged upstream after
# v1.5.0; each patch links its PR. Drop them once a release has them.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-subf-order-shrsi-floor.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-bf16-cmp-signed-zero.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-ups-i8-aie2p.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-srs-saturate-aie2p.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-aie2p-narrow-int-add-srs.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-shift-trunc-srs-floor.patch

# aiecc stripped `align` from the core's LLVM IR, so an unaligned `vector.load`
# read from the aligned address below it; from an open upstream PR.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aiecc-keep-align.patch

# On AIE2P, a loop that loads a multiple of 8 bfp16 blocks in an iteration, from a
# start that is not a multiple of 64 bytes, read wrong blocks; from an open upstream PR.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-bfp16-load-stream-fills.patch

# Narrowing and widening again gave the wide value, and a vector trunci clamped where
# the core saturates; from an open upstream PR and a merged one.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-keep-srs-before-ups.patch

# An integer srs that shifts by 0 changed how its core rounds floats; merged
# upstream after v1.5.0.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aie-srs-by-zero-rounding.patch

# On AIE2P, products of 32 x i8, 32 x i16 and i32 vectors did not compile; from an
# open upstream PR.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-aie2p-integer-multiplies.patch

# Peano's opt cannot read the infinities and NaNs that aiecc wrote; merged upstream
# after v1.5.0.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aiecc-special-float-literals.patch

# A shift to the right changed how its core rounds floats; from an open upstream PR.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-exact-srs.patch

# A trunci of a shift clamped where the core saturates; it follows the two PRs that it
# needs, #4279 and the one of the patch before.
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aievec-shift-trunc-wraps.patch

CMAKE_FLAGS=()
CMAKE_FLAGS+=(-DCMAKE_INSTALL_PREFIX=${prefix})
CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN})
CMAKE_FLAGS+=(-DCMAKE_BUILD_TYPE=Release)

CMAKE_FLAGS+=(-DLLVM_DIR=${WORKSPACE}/srcdir/llvm-install/lib/cmake/llvm)
CMAKE_FLAGS+=(-DMLIR_DIR=${WORKSPACE}/srcdir/llvm-install/lib/cmake/mlir)
CMAKE_FLAGS+=(-DCMAKE_MODULE_PATH=${WORKSPACE}/srcdir/mlir-aie/cmake/modulesXilinx)

CMAKE_FLAGS+=(-DLLVM_ENABLE_RTTI=ON)
CMAKE_FLAGS+=(-DLLVM_ENABLE_ASSERTIONS=OFF)

# The Python bindings want an interpreter and pybind at build time; the tools below
# are this JLL's interface instead.
CMAKE_FLAGS+=(-DAIE_ENABLE_BINDINGS_PYTHON=OFF)
CMAKE_FLAGS+=(-DAIE_ENABLE_PYTHON_PASSES=OFF)
CMAKE_FLAGS+=(-DAIE_ENABLE_XRT_PYTHON_BINDINGS=OFF)
# The configure step still requires an interpreter no older than MLIR's minimum.
CMAKE_FLAGS+=(-DPython3_EXECUTABLE=${host_bindir}/python3)

# chess-clang needs the proprietary Vitis toolchain; the visualizer and LSP server
# are editor conveniences rather than part of the compile path.
CMAKE_FLAGS+=(-DAIE_BUILD_CHESS_CLANG=OFF)
CMAKE_FLAGS+=(-DAIE_BUILD_VISUALIZE=OFF)
CMAKE_FLAGS+=(-DAIE_BUILD_LSP_SERVER=OFF)

# The AIE runtime libraries are compiled *for the accelerator* by Peano, a separate
# LLVM fork that is not here; this builds the host tools only.
CMAKE_FLAGS+=(-DAIE_RUNTIME_TARGETS=)
CMAKE_FLAGS+=(-DAIE_RUNTIME_TEST_TARGET=)

# bootgen vendors lms-hash-sigs, which ships its own endian.h stub and puts that
# directory on the include path (tools/bootgen/CMakeLists.txt). glibc's internal
# `#include <endian.h>` then resolves to that stub instead of the system header,
# so __BYTE_ORDER is left undefined and <bits/waitstatus.h> compiles *both*
# endianness branches of `union wait` -> "duplicate member __w_retcode ...".
# Define the byte-order macros ourselves, matching glibc's exact bodies so the
# normal (non-shadowed) translation units see no redefinition. x86_64 is little
# endian. Applied to C and C++ (bootgen has both). The array is expanded quoted
# below so the spaces in the flag value survive word-splitting.
ENDIAN_DEFS="-D__LITTLE_ENDIAN=1234 -D__BIG_ENDIAN=4321 -D__PDP_ENDIAN=3412 -D__BYTE_ORDER=__LITTLE_ENDIAN"
CMAKE_FLAGS+=(-DCMAKE_C_FLAGS="${ENDIAN_DEFS}")
CMAKE_FLAGS+=(-DCMAKE_CXX_FLAGS="${ENDIAN_DEFS}")

cmake -B build -S . -GNinja "${CMAKE_FLAGS[@]}"
# aiecc is the compile driver: it orchestrates the full lowering and links
# bootgen-lib (built from third_party/bootgen, needs OpenSSL) for direct PDI
# generation, so a design can be taken to a PDI without the Python stack. CDO
# and the NPU instruction stream are emitted by aie-translate, which already
# links xaienginecdo_static from the same submodule. `add_subdirectory(bootgen)`
# and `add_subdirectory(aiecc)` are unconditional, so no extra flags are needed.
ninja -C build -j${nproc} aie-opt aie-translate aiecc

install -Dm755 build/bin/aie-opt "${bindir}/aie-opt${exeext}"
install -Dm755 build/bin/aie-translate "${bindir}/aie-translate${exeext}"
install -Dm755 build/bin/aiecc "${bindir}/aiecc${exeext}"
"""

# mlir-aie's tools drive AIE devices from a Linux host, and the NPUs they target are
# x86_64. Building elsewhere would produce tools with nothing to talk to -- and see
# the note about tablegen in phase 1 before adding a platform.
platforms = [
    Platform("x86_64", "linux"; libc = "glibc"),
]
platforms = expand_cxxstring_abis(platforms)

products = [
    ExecutableProduct("aie-opt", :aie_opt),
    ExecutableProduct("aie-translate", :aie_translate),
    ExecutableProduct("aiecc", :aiecc),
]

# LLVM and MLIR are built above rather than depended on, so there is nothing here
# but what the tools link against besides.
dependencies = [
    Dependency("Zlib_jll"),
    Dependency("CompilerSupportLibraries_jll"),
    Dependency("OpenSSL_jll"), # Required by the bootgen tool
    HostBuildDependency("CMake_jll"), # Pulls in the newest stable version of CMake for the host system
    HostBuildDependency("Python_jll"), # mlir-aie's configure needs Python >= 3.10
]

# MLIR needs C++17, and this much of it needs a compiler that will not fold under it.
build_tarballs(
    ARGS, name, version, sources, script, platforms, products, dependencies;
    preferred_gcc_version = v"10", julia_compat = "1.10"
)
