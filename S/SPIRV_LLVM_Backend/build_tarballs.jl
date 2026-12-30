# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "SPIRV_LLVM_Backend"
version = v"23.1.4"
llvm_version = v"23.1.4"

# This JLL ships `libspirv`, a shared library exposing a small, typed C API (see
# bundled/libspirv.h) over a statically linked, symbol-hidden LLVM SPIR-V
# back-end, replacing the `llc` executable. The package version tracks the
# embedded LLVM's (also reported at runtime by `SPIRVGetLLVMVersion`).
#
# Collection of sources required to build SPIRV_LLVM_Backend.
# LLVM ships a single monorepo source archive (`llvm-project-X.Y.Z.src.tar.xz`).
sources = [
    ArchiveSource("https://github.com/llvm/llvm-project/releases/download/llvmorg-$(llvm_version)/llvm-project-$(llvm_version).src.tar.xz",
                  "819ecf7351f1a66f76b2d701d8942faaf5faeb324cb90c9d5b090de142434bb2"),
    DirectorySource("./bundled")
]

# Bash recipe for building across all platforms
script = raw"""
mv llvm-project-* llvm-project

cd llvm-project/llvm
LLVM_SRCDIR=$(pwd)

# Workaround for building with an old macOS SDK that lacks a working
# __builtin_available (still applicable on LLVM 23).
# LLVM installs process-wide signal handlers (and, on Windows, an unhandled-
# exception filter) when it registers files to remove on crash, e.g. for lld's
# output file, and when a CrashRecoveryContext is enabled. Embedded in Julia,
# which synchronises its threads with SIGSEGV, those handlers are fatal: they
# intercept the host's signals and re-raise them with a different siginfo.
# Make every such installation a no-op; the library never wants them.
atomic_patch -p1 $WORKSPACE/srcdir/patches/no-process-wide-handlers.patch
atomic_patch -p1 $WORKSPACE/srcdir/patches/avoid_builtin_available.patch
# Backport of https://github.com/llvm/llvm-project/pull/204231 ("[SPIRV]
# Legalize i1 min/max before selection"; merged after the 23.x branch).
atomic_patch -p1 $WORKSPACE/srcdir/patches/minmax_i1.patch
# Backport of https://github.com/llvm/llvm-project/pull/204239 ("[SPIR-V] Lower
# nested aggregate insertvalue operands"; merged after the 23.x branch).
atomic_patch -p1 $WORKSPACE/srcdir/patches/nested_aggregate_insertvalue.patch
# Fix direct returns of aggregate extractvalue results, such as the LLVM IR
# emitted for non-inlined SMatrix{1,1} returns.
atomic_patch -p1 $WORKSPACE/srcdir/patches/aggregate_extractvalue_return.patch
# Backport of https://github.com/llvm/llvm-project/pull/227599 ("[SPIR-V] Fix
# pointee types of pointers extracted from or inserted into aggregates"; merged
# after the 23.x branch), for Julia's bits-union return values.
atomic_patch -p1 $WORKSPACE/srcdir/patches/aggregate_member_pointee_types.patch
# Backport of https://github.com/llvm/llvm-project/pull/209232 ("[SPIR-V]
# Preserve signed i1 semantics in sitofp"; merged after the 23.x branch), so
# that `sitofp i1 true` gives -1.0 instead of 1.0.
atomic_patch -p1 $WORKSPACE/srcdir/patches/sitofp_signed_i1.patch
# Backport of https://github.com/llvm/llvm-project/pull/229444 ("[SPIRV] Don't
# cache SyncScope IDs across LLVMContexts in getMemScope"; still open
# upstream): with a fresh context per compilation, later modules got wrong
# atomic scopes (e.g. Subgroup instead of Device).
atomic_patch -p1 $WORKSPACE/srcdir/patches/getmemscope_per_context.patch
# Backport of https://github.com/llvm/llvm-project/pull/223023 ("[SPIR-V] Add
# storage class bits to fence and generic atomic semantics"; merged after the
# 23.x branch), without which fences order no memory.
atomic_patch -p1 $WORKSPACE/srcdir/patches/fence_storage_class.patch
# Backport of https://github.com/llvm/llvm-project/pull/229720 ("[SPIR-V] Type
# the format string of unmangled printf calls as i8"; approved upstream), without
# which IGC asserts on kernels with multiple printf format strings.
atomic_patch -p1 $WORKSPACE/srcdir/patches/printf_unmangled.patch
# Backport of https://github.com/llvm/llvm-project/pull/231150 ("[SPIR-V]
# Decompose bool vector bitcasts element-wise"; open upstream), without which
# bitcasts between vectors and bool vectors of more than 64 lanes fail with
# "Unsupported Integer width!", e.g. for KernelAbstractions sub-group shuffles of
# structs with a Bool field.
atomic_patch -p1 $WORKSPACE/srcdir/patches/bool_vector_bitcast_wide.patch
# Backport of https://github.com/llvm/llvm-project/pull/231173 ("[SPIR-V] Fix
# FPFastMathDefault type lookup for calls and post-isel registers"; open
# upstream), without which kernels with an FPFastMathDefault execution mode
# segfault when MachineCSE hoists a floating-point instruction at -O2.
atomic_patch -p1 $WORKSPACE/srcdir/patches/fp_fast_math_default_type.patch
# Backport of https://github.com/llvm/llvm-project/pull/225667 ("[SPIR-V] Lower
# llvm.minimum/maximum instead of selecting fmin/fmax"; merged after the 23.x
# branch), without which `llvm.minimum`/`llvm.maximum` ignore NaNs and don't
# order signed zeros. 23.x lacks SPV_EXT_long_vector, so its long-vector
# changes and tests are left out. Shaders need the `copysign` lowering of
# https://github.com/llvm/llvm-project/pull/217421 (also merged after 23.x;
# only its SPIR-V part is backported).
atomic_patch -p1 $WORKSPACE/srcdir/patches/copysign_shader.patch
atomic_patch -p1 $WORKSPACE/srcdir/patches/fminimum_fmaximum.patch
# Revalidate the operands of a PHI or select whose pointee type is changed
# after its operands were checked (not yet submitted upstream), without which a
# null incoming value can keep the old pointer type and spirv-val rejects the
# OpPhi or OpSelect. LoopSimplify, which runs for OpenCL since LLVM 23, creates
# the PHI chains that trigger it.
atomic_patch -p1 $WORKSPACE/srcdir/patches/phi_select_retyped_operands.patch
# Backport of https://github.com/llvm/llvm-project/pull/239575 ("[SPIR-V]
# Switch on an integer when the condition is an i1"; still open upstream): i1
# is a boolean in SPIR-V, which OpSwitch doesn't take as its selector, so
# spirv-val rejected it. InstCombine leaves such switches when it narrows their
# conditions, e.g. in Julia's union splits.
atomic_patch -p1 $WORKSPACE/srcdir/patches/bool_switch_selector.patch
# Backport of https://github.com/llvm/llvm-project/pull/229289 ("[SPIRV] Fix
# invalid SPIR-V for loops with switch headers"; merged after the 23.x branch).
# Since LLVM 23, OpenCL loops with unroll hints get an OpLoopMerge, which was
# emitted after the OpSwitch of a header ending in a switch, so spirv-val
# rejected the module. Julia emits such headers for `x^n` with an integer `n`
# in loops that IRCE cloned or `@unroll` annotated (JuliaGPU/KernelAbstractions.jl#959).
atomic_patch -p1 $WORKSPACE/srcdir/patches/loop_merge_switch_header.patch
# Backport of https://github.com/llvm/llvm-project/pull/240309 ("[SPIR-V] Fix
# the overflow flag of llvm.smul.with.overflow"; open upstream): the flag tested
# the high half of the product against zero, so negative products overflowed
# (Julia's `checked_mul(-1, 1)` threw) and some overflows went unnoticed.
atomic_patch -p1 $WORKSPACE/srcdir/patches/smul_overflow_flag.patch
# Backport of https://github.com/llvm/llvm-project/pull/229678 ("[SPIRV] Re-sort
# basic blocks after LoopSimplify for non-shader targets"; merged after the 23.x
# branch). Since LLVM 23, LoopSimplify runs for OpenCL after the blocks were
# sorted, so a dedicated exit or preheader it inserts could precede its
# dominator, and spirv-val rejected the module (JuliaGPU/KernelAbstractions.jl#894).
atomic_patch -p1 $WORKSPACE/srcdir/patches/resort_blocks_after_loopsimplify.patch
# Backport of https://github.com/llvm/llvm-project/pull/245982 ("[SPIR-V] Clamp
# memory access alignments to 2^31"; open upstream): an access alignment of
# 2^32, which InferAlignment gives to accesses of null, was truncated to an
# invalid `Aligned 0`. Julia emits such accesses in dead code that unboxes a
# union value (JuliaGPU/OpenCL.jl#631).
atomic_patch -p1 $WORKSPACE/srcdir/patches/clamp_access_alignment.patch
# Backport of https://github.com/llvm/llvm-project/pull/248222 ("[SPIRV] Keep
# merge instructions adjacent to their branches"; open upstream): MachineCSE
# hoisted instructions between an OpLoopMerge and its branch, which spirv-val
# rejects. Since LLVM 23, OpenCL loops with unroll hints get an OpLoopMerge, such
# as the post-loops IRCE splits off Julia's bounds-checked loops
# (JuliaGPU/GPUArrays.jl#871).
atomic_patch -p1 $WORKSPACE/srcdir/patches/merge_terminators.patch
# Backport of https://github.com/llvm/llvm-project/pull/236331 ("[SPIR-V] Deduce
# nested types only from constant aggregate operands"; merged after the 23.x
# branch), without which a pointer to a stored struct of pointers got a pointee
# type with a level of nesting per field, which spirv-val rejects from 256
# fields. #227599 above makes every such struct trigger this.
atomic_patch -p1 $WORKSPACE/srcdir/patches/nested_types_constant_aggregates.patch

install_license LICENSE.TXT

# The very first thing we need to do is to build llvm-tblgen for x86_64-linux-muslc
# This is because LLVM's cross-compile setup is kind of borked, so we just
# build the tools natively ourselves, directly.  :/

# Build llvm-tblgen and llvm-config
mkdir ${WORKSPACE}/bootstrap
pushd ${WORKSPACE}/bootstrap
CMAKE_FLAGS=()
CMAKE_FLAGS+=(-DLLVM_TARGETS_TO_BUILD:STRING=host)
CMAKE_FLAGS+=(-DLLVM_HOST_TRIPLE=${MACHTYPE})
CMAKE_FLAGS+=(-DCMAKE_BUILD_TYPE=Release)
CMAKE_FLAGS+=(-DLLVM_ENABLE_PROJECTS='llvm')
CMAKE_FLAGS+=(-DCMAKE_CROSSCOMPILING=False)
CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_HOST_TOOLCHAIN})
cmake -GNinja ${LLVM_SRCDIR} ${CMAKE_FLAGS[@]}
ninja -j${nproc} llvm-tblgen llvm-config
popd

# Let's do the actual build within the `build` subdirectory
mkdir ${WORKSPACE}/build && cd ${WORKSPACE}/build
CMAKE_FLAGS=()

# Tell LLVM where our pre-built tblgen tools are
CMAKE_FLAGS+=(-DLLVM_TABLEGEN=${WORKSPACE}/bootstrap/bin/llvm-tblgen)
CMAKE_FLAGS+=(-DLLVM_CONFIG_PATH=${WORKSPACE}/bootstrap/bin/llvm-config)

# Install things into $prefix
CMAKE_FLAGS+=(-DCMAKE_INSTALL_PREFIX=${prefix})

# Explicitly use our cmake toolchain file and tell CMake we're cross-compiling.
# On Windows, build with the Clang/LLD toolchain: the library below is linked
# with lld (GNU ld is pathologically slow producing a DLL out of large static
# LLVM archives), and mixing GCC-built archives into a Clang/LLD link is not a
# combination we want to debug.
if [[ "${target}" == *mingw* ]]; then
    CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN%.*}_clang.cmake)
    CXX_FLAGS="-pthread"
elif [[ "${target}" == *-linux-* ]]; then
    CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN})
    # glibc treats STB_GNU_UNIQUE symbols as process-unique regardless of
    # visibility, which would let two LLVMs in one process share state. The
    # flag is GCC-only (FreeBSD and macOS build with clang, which never emits
    # such symbols).
    CXX_FLAGS="-fno-gnu-unique"
else
    CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN})
    CXX_FLAGS=""
fi
CMAKE_FLAGS+=(-DCMAKE_CXX_FLAGS="${CXX_FLAGS}")
CMAKE_FLAGS+=(-DCMAKE_CROSSCOMPILING:BOOL=ON)

# Release build for best performance
CMAKE_FLAGS+=(-DCMAKE_BUILD_TYPE=Release)

# Only build the SPIR-V back-end
CMAKE_FLAGS+=(-DLLVM_TARGETS_TO_BUILD=SPIRV)

# Turn on ZLIB
CMAKE_FLAGS+=(-DLLVM_ENABLE_ZLIB=ON)
# Turn off XML2 and ZSTD to avoid unnecessary dependencies
CMAKE_FLAGS+=(-DLLVM_ENABLE_ZSTD=OFF)
CMAKE_FLAGS+=(-DLLVM_ENABLE_LIBXML2=OFF)

# Disable useless things like docs, terminfo, etc....
CMAKE_FLAGS+=(-DLLVM_INCLUDE_DOCS=Off)
CMAKE_FLAGS+=(-DLLVM_ENABLE_TERMINFO=Off)
CMAKE_FLAGS+=(-DHAVE_HISTEDIT_H=Off)
CMAKE_FLAGS+=(-DHAVE_LIBEDIT=Off)

cmake -GNinja ${LLVM_SRCDIR} ${CMAKE_FLAGS[@]}
# Building `llc` builds exactly the component archives the library needs; the
# executable itself is not shipped.
ninja -j${nproc} llc

# Build libspirv: one translation unit over the static component archives, with
# every LLVM symbol hidden so only the SPIRV* API is exported. That isolation is
# what allows loading the library next to Julia's own LLVM (or a sibling
# back-end library) in one process. The API TU is compiled with exceptions so
# that a `report_fatal_error` can be turned into an error return. It uses the
# back-end's private headers (extension handling), hence the in-tree includes.
cd ${WORKSPACE}/srcdir
COMMON_FLAGS=(-O2 -std=c++17 -fPIC
    -fvisibility=hidden -fvisibility-inlines-hidden -fno-rtti -fexceptions
    -ffunction-sections -fdata-sections
    -D_GNU_SOURCE -D__STDC_CONSTANT_MACROS -D__STDC_FORMAT_MACROS -D__STDC_LIMIT_MACROS
    -I${LLVM_SRCDIR}/include -I${WORKSPACE}/build/include
    -I${LLVM_SRCDIR}/lib/Target/SPIRV -I${WORKSPACE}/build/lib/Target/SPIRV)
if [[ "${target}" == *-apple-* ]]; then
    # ld64 resolves across archives on its own and has no --start-group.
    LLVM_LIBS=(${WORKSPACE}/build/lib/libLLVM*.a)
else
    LLVM_LIBS=(-Wl,--start-group ${WORKSPACE}/build/lib/libLLVM*.a -Wl,--end-group)
fi
# The functions declared in the header are exactly what gets exported.
API=$(sed -n 's/.*\b\(SPIRV[A-Za-z0-9]*\)(.*/\1/p' libspirv.h | sort -u)
if [[ "${target}" == *mingw* ]]; then
    # Clang/LLD, see above. Export only the dllexport'd API: auto-export would
    # overflow the 64K PE export limit with the static LLVM.
    LINKER=${target}-clang++
    COMMON_FLAGS+=(-pthread)
    LINK_FLAGS=(-Wl,--exclude-all-symbols -Wl,--gc-sections
        -L${prefix}/lib -lz -lole32 -luuid -lpsapi -lshell32 -ladvapi32 -lws2_32 -lntdll)
elif [[ "${target}" == *-apple-* ]]; then
    LINKER=${CXX}
    printf '_%s\n' ${API} > libspirv.exports
    LINK_FLAGS=(-Wl,-exported_symbols_list,libspirv.exports -Wl,-dead_strip
        -L${prefix}/lib -lz -lpthread -ldl -lm)
else
    LINKER=${CXX}
    if [[ "${target}" == *-linux-* ]]; then
        COMMON_FLAGS+=(-fno-gnu-unique)
    fi
    echo "{ global: $(printf '%s; ' ${API}) local: *; };" > libspirv.map
    LINK_FLAGS=(-Wl,--exclude-libs,ALL -Wl,-Bsymbolic -Wl,--gc-sections
        -Wl,--version-script=libspirv.map
        -L${prefix}/lib -lz -lpthread -lm)
    if [[ "${target}" == *-freebsd* ]]; then
        # No -z defs: `environ`, which LLVM's process support references, is
        # defined by the executable's startup code on FreeBSD, not by libc.
        LINK_FLAGS+=(-lexecinfo)
    else
        LINK_FLAGS+=(-Wl,-z,defs -ldl)
    fi
fi
mkdir -p ${libdir} ${includedir}
${LINKER} -shared -o ${libdir}/libspirv.${dlext} ${COMMON_FLAGS[@]} libspirv.cpp \
    ${LLVM_LIBS[@]} ${LINK_FLAGS[@]}
install -Dm644 libspirv.h ${includedir}/libspirv.h

# Show what got exported: only the SPIRV* API, and (on ELF) no STB_GNU_UNIQUE
# symbols, which would defeat the isolation.
if [[ "${target}" == *-linux-* || "${target}" == *-freebsd* ]]; then
    echo "exported symbols:"; nm -D --defined-only ${libdir}/libspirv.${dlext} | grep -v ' [wv] '
    echo "STB_GNU_UNIQUE symbols: $(readelf -Ws ${libdir}/libspirv.${dlext} | grep -c UNIQUE)"
elif [[ "${target}" == *-apple-* ]]; then
    echo "exported symbols:"; nm -gU ${libdir}/libspirv.${dlext}
fi
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
# `libspirv` is not dlopen'ed at `__init__` time: it is tens of MB, and the first
# `ccall` into it loads it on demand.
products = Product[
    LibraryProduct("libspirv", :libspirv; dont_dlopen=true),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("Zlib_jll")
]

# LLVM 22 raised its minimum macOS deployment target to 11.0, and LLVM 23's
# headers no longer compile against the older SDK's libc++. The helper only
# redirects x86_64-apple-darwin; aarch64-apple-darwin already uses an 11.1 SDK.
sources, script = require_macos_sdk("11.0", sources, script)

build_tarballs(ARGS, name, version, sources, script,
               platforms, products, dependencies;
               preferred_gcc_version=v"10", julia_compat="1.6")

# bump
