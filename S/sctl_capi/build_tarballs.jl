# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "microarchitectures.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "sctl_capi"
version = v"0.1.0"
# GCC 11 keeps C++ runtime requirements within Julia 1.10's bundled GCC runtime.
preferred_gcc_version = v"11"

sources = [
    GitSource("https://github.com/xuanzhaogao/sctl_capi.git",
              "09a276c4ea4a98496cb1f8c57b6b26e31f8dc93d"; unpack_target = "."),
    GitSource("https://github.com/dmalhotra/SCTL.git", "12e7336db96b033718c7c45bfeb28583baa07733"),
    GitSource("https://github.com/dmalhotra/pvfmm.git", "b825867777ffd12c04735ffa4c1a089ae43522f0"),
    DirectorySource(joinpath(@__DIR__, "bundled")),
]

script = raw"""
cd "${WORKSPACE}/srcdir"
(cd SCTL && atomic_patch -p1 ../patches/SCTL-exact-near.patch)
(cd pvfmm && atomic_patch -p1 ../patches/pvfmm-skip-ulist.patch)
if [[ "${target}" == *-apple-darwin* ]]; then
    (cd SCTL && atomic_patch -p1 ../patches/SCTL-macos-compat.patch)
fi

openmp_cxxflags="-fopenmp"
openmp_ldflags="-fopenmp"
case "${target}" in
    *-apple-darwin*|*-freebsd*)
        openmp_cxxflags="-Xpreprocessor -fopenmp -I${includedir}"
        openmp_ldflags="-L${libdir} -lomp"
        ;;
esac

make -C sctl_capi/csrc -j"${nproc}" MARCH= BLAS=lbt APPLY_PATCHES=0 \
    DLEXT="${dlext}" OPENMP_CXXFLAGS="$openmp_cxxflags" OPENMP_LDFLAGS="$openmp_ldflags" \
    SCTL_ROOT="$PWD/SCTL" PVFMM_ROOT="$PWD/pvfmm" \
    PREFIX="${prefix}" libdir="${libdir}" includedir="${includedir}" install

cp sctl_capi/LICENSE LICENSE-MIT
cp sctl_capi/NOTICE NOTICE
printf '\nC API source: https://github.com/xuanzhaogao/sctl_capi\n' >> NOTICE
cp SCTL/LICENSE LICENSE-SCTL-Apache-2.0
cp SCTL/NOTICE NOTICE-SCTL
cp pvfmm/COPYING LICENSE-PVFMM-LGPL-3.0
install_license LICENSE-MIT
install_license NOTICE
install_license LICENSE-SCTL-Apache-2.0
install_license NOTICE-SCTL
install_license LICENSE-PVFMM-LGPL-3.0
install_license sctl_capi/licenses/GPL-3.0.txt

# SCTL's OpenMP communication code includes attribution from usort.
sed -n '/^\/\/ Copyright (c) 2016 Hari Sundar$/,/^\/\/ SOFTWARE\.$/s/^\/\/ *//p' \
    SCTL/include/sctl/comm.txx > LICENSE-usort-MIT
install_license LICENSE-usort-MIT
if [[ "${target}" == aarch64-* ]]; then
    # The pinned SCTL header carries both the SSE2NEON and SCTL modification notices.
    { head -n 4 SCTL/include/sctl/sse2neon.h
      sed -n '/^\/\*$/,/^ \*\/$/p; /^ \*\/$/q' SCTL/include/sctl/sse2neon.h
    } > LICENSE-sse2neon-MIT
    install_license LICENSE-sse2neon-MIT
fi
"""

# SCTL uses C++17 aligned new/delete. Keep Intel macOS deployment at 10.15,
# above the 10.13 minimum for those operators.
sources, script = require_macos_sdk("10.15", sources, script)

# The BLAS adapter uses the 64-bit Fortran interface.
platforms = filter(p -> nbits(p) == 64, supported_platforms())
filter!(p -> !Sys.iswindows(p), platforms) # MinGW lacks SCTL's required execinfo.h.
filter!(p -> libc(p) != "musl", platforms) # SCTL's stack tracer also requires execinfo.h on Linux.
filter!(p -> arch(p) != "powerpc64le", platforms) # The long-double precision calculation fails in GCC.
# The riscv64 build is left to CI.
platforms = expand_cxxstring_abis(platforms)
# The library has no runtime ISA dispatch. Ship optimized variants for x86-64 Linux.
platforms = expand_microarchitectures(platforms, ["x86_64", "avx", "avx2", "avx512"]; filter = Sys.islinux)

augment_platform_block = """
    $(MicroArchitectures.augment)

    function augment_platform!(platform::Platform)
        @static if Sys.ARCH === :x86_64
            arch(platform) == "x86_64" && return augment_microarchitecture!(platform)
        end
        return platform
    end
    """

products = [LibraryProduct("libsctl_capi", :libsctl_capi)]
dependencies = [
    # BLAS/LAPACK pointers are registered by the caller at runtime.
    Dependency("CompilerSupportLibraries_jll"; compat = "1.0.5", platforms = filter(Sys.islinux, platforms)),
    # Clang emits __kmpc_dispatch_deinit for OpenMP loops. libomp 18 lacks it.
    Dependency("LLVMOpenMP_jll", v"19.1.7"; compat = "19.1.7 - 23", platforms = filter(Sys.isbsd, platforms)),
]

# BinaryBuilder 0.6.6 can misclassify VEX vpgatherq* instructions in AVX2 builds
# as AVX-512. The AVX2 instruction encodings can be checked with objdump -d.
# FreeBSD's libgcc_s.so.1 is part of base. The auditor can miss this system
# library when resolving dependencies outside the target OS.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat = "1.10", preferred_gcc_version, augment_platform_block)
