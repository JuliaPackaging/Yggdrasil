# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message
using BinaryBuilder, Pkg

name = "FastFlowLM"
version = v"1.0.16"

sources = [
    GitSource("https://github.com/FastFlowLM/FastFlowLM.git",
              "4bbd15c1e91b1e10bfaa334910257af880f62cb3"; tag="v$(version)"),
    DirectorySource("./bundled"),
]

script = "FLM_VERSION=$(version)\n" * raw"""
cd ${WORKSPACE}/srcdir/FastFlowLM
git submodule update --init --recursive
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/tokenizers-cargo-target.patch

# The image's CMake is older than the 3.22 that src/CMakeLists.txt requires
apk del cmake

# The repository's prebuilt engine libraries and libaiebu.a need glibc 2.38.
# Rebuild the engines, against the aiebu (library and headers) of xrt_jll.
rm -v src/lib/xrt/*.so
cp -v ${libdir}/libaiebu.a src/lib/xrt/
cp -v ${includedir}/aiebu/*.h src/include/aiebu/
cp -v ${includedir}/aiebu/*.h flm-dev-kit/FLM_DLL/include/aiebu/

# BinaryBuilder's compiler wrappers reject -ffast-math
find flm-dev-kit/FLM_DLL -name Makefile -o -name '*.mk' | xargs sed -i 's/-ffast-math//g'

# The engine Makefiles hardcode g++-13, and read VERBOSE, which is "true" in a
# `--verbose` build, as the level of their own run-time logging
mkdir -vp ${WORKSPACE}/shim
ln -sv "$(command -v ${CXX})" ${WORKSPACE}/shim/g++-13
PATH="${WORKSPACE}/shim:${PATH}" XRT_ROOT=${prefix} VERBOSE=0 bash flm-dev-kit/FLM_DLL/build.sh

cp -v flm-dev-kit/FLM_DLL/build/lib/*.so src/lib/xrt/

# NPU_VERSION is the Windows driver version; it is only printed on Linux
cmake -S src -B build -G Ninja \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DFLM_VERSION=${FLM_VERSION} \
    -DNPU_VERSION=32.0.203.304 \
    -DCMAKE_XCLBIN_PREFIX=${prefix}/share/flm
cmake --build build --parallel ${nproc}
cmake --install build

install_license LICENSE_RUNTIME.txt LICENSE_BINARY.txt THIRD_PARTY_NOTICES.txt
"""

# The Ryzen AI NPU and xrt_jll's XDNA shim exist on x86_64 Linux (glibc) only
platforms = filter!(p -> Sys.islinux(p) && arch(p) == "x86_64" && libc(p) == "glibc",
                    supported_platforms())
platforms = expand_cxxstring_abis(platforms)

# The libraries that flm loads for the models it runs
engines = [
    "cohere_asr_npu", "d3_npu", "dequant", "gemm", "gemma4_12b_npu", "gemma4e_dflash",
    "gemma4e_dflash_flash", "gemma4e_flash", "gemma4e_npu", "gemma_embedding", "gemma_npu",
    "gemma_text_npu", "gpt_oss_npu", "hunyuan_npu", "hy_mem_npu", "inkling2_npu", "lfm2_npu",
    "lfm3_npu", "llama_npu", "lm_head", "mha", "minicpm5_moe_npu", "minicpm_ocr_npu",
    "minicpm_v_4_7_bf16_npu", "minicpm_v_4_7_moe_npu", "minicpm_v_4_7_npu",
    "minicpm_v_4_7_q80_npu", "nanbeige_npu", "phi4_npu", "q4_npu_eXpress", "qwen2_npu",
    "qwen2vl_npu", "qwen3_5_omni_npu", "qwen3_5vl_npu", "qwen3_6_moe_npu", "qwen3_8mtp_npu",
    "qwen3_asr_npu", "qwen3_npu", "qwen3vl_flash", "qwen3vl_npu", "qwen4_moe_npu",
    "whisper_npu",
]

products = [
    ExecutableProduct("flm", :flm),
    # Only flm uses the engines, and they contain AVX-512 code, so the JLL does not load them
    [LibraryProduct("lib$(engine)", Symbol("lib$(engine)"); dont_dlopen=true) for engine in engines]...,
    FileProduct("share/flm/model_list.json", :model_list),
    FileProduct("share/flm/xclbins", :xclbins),
]

dependencies = [
    Dependency("xrt_jll"; compat="2.28"),
    # The server needs Boost >= 1.81 (boost::core::string_view)
    Dependency("boost_jll"; compat="=1.87.0"),
    Dependency("LibCURL_jll"; compat="7.73, 8"),
    Dependency("libedit_jll"; compat="3.1.20260512"),
    # libgomp, and the libstdc++ of GCC 13, which Julia has shipped since 1.10
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5"),
    HostBuildDependency("CMake_jll"),
]

# GCC 13 is the first with <stdfloat>. The cc crate compiles oniguruma with
# -march=x86-64, which the compiler wrappers reject unless the lock is off.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", compilers=[:c, :rust], preferred_gcc_version=v"13",
               lock_microarchitecture=false)
