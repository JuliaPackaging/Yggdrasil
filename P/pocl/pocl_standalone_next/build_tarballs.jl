# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

# This is the standalone (OpenCL-less) variant of the PoCL 7.2 track: instead of an ICD
# driver loaded by an OpenCL ICD loader, it builds a directly-linkable library
# (`libpocl_standalone`) whose OpenCL entrypoints are renamed to `PO<cl_function>`
# (RENAME_POCL). That lets it be used as a CPU back-end (e.g. by KernelAbstractions.jl's
# nanoOpenCL) without an OpenCL.jl/ICD dependency, while still coexisting in-process with a
# real OpenCL ICD targeting other GPUs. The actual build lives in ../common.jl, shared with
# the `pocl_next` (ICD) variant and selected via its `standalone` argument (true here).
# Like `pocl_next` this is a JIT build, so it needs no run-time clang/lld/llvm-spirv tooling.
#
# This is the experimental counterpart of `pocl_standalone`, for trying out PoCL changes in
# KernelAbstractions.jl before they move into `pocl_standalone`. It currently adds the
# `pocl-spirv32` series (SPIR-V on 32-bit x86, JuliaGPU/pocl#3; see ../common.jl), and ships
# the same library under the same product name, so that pointing pocl_standalone_jll's
# `libpocl_path` preference at it, or swapping the dependency, is all it takes to use it.

name = "pocl_standalone_next"
# upstream's 7.2 maintenance branch plus our patch series; bumped past 7.2 when the series
# changes API (7.2.1 added cl_pocl_cpu_compute_units, 7.2.2 removed it again, 7.2.3 adds
# cl_pocl_host_kernel)
version = v"7.2.3"
# Unlike the stable recipes, built with LLVM 23 (which PoCL 7.2 accepts but doesn't
# officially support), to try it before moving them: its translator reads
# SPV_KHR_float_controls2, which carries `contract` so that `muladd` can fuse into an FMA,
# and it fixes LLVM 22 rounding <8 x bfloat> arithmetic wrongly for AArch64 targets without
# BF16 (JuliaGPU/KernelAbstractions.jl#949).
# On macOS, clang 23 tunes the kernel library for apple-m5 by default, which keeps the
# inliner from inlining its barrier helpers into kernels; patch 0051 fixes that.
llvm_version = v"23.1.4"
macos_sdk_version = "11.0"

# Build

# Collection of sources required to complete build
sources = [
    DirectorySource("../pocl_next/bundled"),
    GitSource("https://github.com/pocl/pocl",
              "0a8861d1b989a926dcdf506aeed69d0de2394274"), # release_next (v7.2 + backports)
    # vendored SPIR-V translator, built as a static library against our LLVM (see
    # common.jl); this is the latest LLVM-23.1 maintenance revision.
    GitSource("https://github.com/KhronosGroup/SPIRV-LLVM-Translator.git",
              "db5855d76a0ff33228bcf48032b350b25dcdbcf2"),
]

#=

PoCL wants to be linked against LLVM for run-time code generation, but also generates code
at compile time using LLVM tools, so we need to carefully select which of the different
builds of LLVM we need:

- the Dependency one, in $prefix: everything we want, but can't use it during the build as
  its binaries aren't executable here (hopefully they will be with BinaryBuilder2.jl).
- the HostDependency one, in $host_prefix: can't emit code for the target, but provides an
  llvm-config returning the right flags. so we use it as the llvm-config during the build,
  spoofing the returned paths to the Dependency ones.
- the native toolchain: supports the target, but can't be linked against, and provides the
  wrong LLVM flags. so we only use its tools during the build, requiring that the chosen
  LLVM version is compatible with the one used at run time, to avoid IR incompatibilities.

=#

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())
## we don't build LLVM 15+ for i686-linux-musl.
filter!(p -> !(arch(p) == "i686" && libc(p) == "musl"), platforms)
## PoCL doesn't support 32-bit Windows
filter!(p -> !(arch(p) == "i686" && os(p) == "windows"), platforms)

include("../common.jl")

# LLVM 22 and later require macOS 11.0. The shared helper installs the SDK and redirects
# the toolchain without modifying the read-only rootfs.
sources, macos_sdk_script = require_macos_sdk(macos_sdk_version, sources, "")

# The products that we will ensure are always built
products = [
    LibraryProduct(["libpocl_standalone", "pocl_standalone"], :libpocl),
    ExecutableProduct("poclcc", :poclcc),
]

# Dependencies that must be installed before this package can be built.
#
# Unlike the `pocl_next` (ICD) variant, the standalone build does not use an OpenCL ICD
# loader (ENABLE_ICD=OFF) and uses PoCL's vendored OpenCL headers, so OpenCL_jll and
# OpenCL_Headers_jll are not needed. As with `pocl_next`, the JIT build no longer shells
# out to an external linker or clang at run time (no LLD_unified_jll/Clang_unified_jll);
# with Level Zero disabled there is no spirv-link consumer (no SPIRV_Tools_jll); and the
# SPIR-V translator is vendored and statically linked (no SPIRV_LLVM_Translator_jll).
# LLVM_full_jll is only a build dependency because it is linked statically into libpocl.
dependencies = [
    HostBuildDependency(PackageSpec(name="LLVM_full_jll", version=string(llvm_version))),
    BuildDependency(PackageSpec(name="LLVM_full_jll", version=string(llvm_version))),
    Dependency("Hwloc_jll"),
    xml2_build_dependency(platforms), # see common.jl
    Dependency("Zstd_jll"), # our LLVM builds have LLVM_ENABLE_ZSTD=ON
    # Vectorize OpenCL math builtins via SLEEF's libmvec-ABI library (libsleefgnuabi), which
    # the in-process JIT dlopens at run time (see common.jl for the matching CMake flags). Only
    # on x86_64/aarch64 Linux and FreeBSD, the ELF targets where LLVM maps a veclib *and*
    # SLEEF_jll ships libsleefgnuabi (macOS has no GNUABI variant, Windows has no SLEEF_jll).
    # This has to be declared here, not per platform in the loop below: the JLL's Project.toml
    # comes from the last (registering) `build_tarballs` call, which isn't one of these.
    Dependency("SLEEF_jll"; platforms=filter(platforms) do p
        (Sys.islinux(p) || Sys.isfreebsd(p)) && arch(p) in ["x86_64", "aarch64"]
    end),
]

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue

    platform_sources = deepcopy(sources)
    if needs_llvm_vplan_fix(platform)
        append!(platform_sources, llvm_vplan_fix_sources)
    end
    platform_dependencies = deepcopy(dependencies)

    # On Windows we now link PoCL with the Clang/lld toolchain, but still build against this
    # GCC's MinGW sysroot and libstdc++, so its version must stay compatible with the
    # Clang-built LLVM_full_jll's libstdc++ ABI. (Previously pinned to 13 for GNU ld's
    # `.drectve -exclude-symbols`, used to dodge the PE export-ordinal limit; lld no longer
    # needs that -- it exports only the dllexport'd public API instead.)
    # _Float16 host support (cl_khr_fp16) requires the host C/C++ compiler to know the
    # `_Float16` type, which GCC only gained in v12 (HOST_COMPILER_SUPPORTS_FLOAT16 fails
    # on GCC 10/11 -> FP16 silently disabled). Keep >=12 so FP16 is enabled on the builds.
    preferred_gcc_version = if Sys.iswindows(platform)
        v"13"
    else
        v"12"
    end

    push!(builds, (; platform,
                     preferred_gcc_version,
                     sources=platform_sources,
                     dependencies=platform_dependencies))
end

# don't allow `build_tarballs` to override platform selection based on ARGS.
# we handle that ourselves by calling `should_build_platform`
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)

# `--register` and `--deploy` should only be passed to the final `build_tarballs` invocation
non_reg_ARGS = filter(non_platform_ARGS) do arg
    arg != "--register" && !startswith(arg, "--deploy")
end

for (i,build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, macos_sdk_script * build_script(true; spirv32=true),
                   [build.platform], products, build.dependencies;
                   build.preferred_gcc_version,
                   preferred_llvm_version=Base.thismajor(llvm_version),
                   # libpocl needs the libgcc_s of GCC 12 (for its FP16 helpers), which Julia
                   # bundles since 1.8; 1.10 is the oldest version the users of these JLLs support
                   julia_compat="1.10", init_block=init_block(true))
end

# Build trigger: 16
