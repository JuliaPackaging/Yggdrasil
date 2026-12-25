using BinaryBuilder, Pkg

name = "CertPolySolve"
version = v"0.8.0"

sources = [
    GitSource("https://github.com/orebas/certpolysolve.git",
              "df4a908952e594baef3dc4cda2652b0aa0e0ce8d"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/certpolysolve
args=()
if [[ ${target} == *mingw* ]]; then
    # FLINT_jll loads libflint.dll. Its import library names libflint.24.0.0.dll,
    # which the Windows loader cannot find. Import by the already loaded name.
    echo EXPORTS > flint.def
    echo "flint_version DATA" >> flint.def
    nm -g --defined-only "${prefix}/lib/libflint.dll.a" | awk '$2 == "T" {print $3}' >> flint.def
    dlltool -d flint.def -D libflint.dll -l libflint.dll.a
    args+=("-DFLINT_LIBRARY=${PWD}/libflint.dll.a")
elif [[ ${target} == x86_64-apple-darwin* ]]; then
    # __builtin_cpu_supports needs __cpu_model for AVX2/FMA dispatch on Intel Macs.
    args+=("-DCMAKE_SHARED_LINKER_FLAGS=-L${libdir}/darwin -lclang_rt.osx")
fi
cmake -S . -B build \
    -DCMAKE_TOOLCHAIN_FILE="${CMAKE_TARGET_TOOLCHAIN}" \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DFLINT_ROOT="${prefix}" \
    -DBUILD_TESTING=OFF \
    "${args[@]}"
cmake --build build --target certpolysolve --parallel ${nproc}
cmake --install build
install_license COPYING COPYING.LESSER licenses/*.txt
"""

# The default macOS SDK lacks the C++20 <concepts> and <coroutine> headers.
include("../../platforms/macos_sdks.jl")
sources, script = require_macos_sdk("14.0", sources, script; deployment_target="10.15")

platforms = supported_platforms()
# The certified binomial bounds require 64-bit FLINT limbs.
filter!(p -> nbits(p) == 64, platforms)
platforms = expand_cxxstring_abis(platforms)

products = [LibraryProduct("libcertpolysolve", :libcertpolysolve)]

dependencies = [
    # FLINT maps 3.6.x to 301.600.x. Coordinate this range with Nemo.
    Dependency("FLINT_jll"; compat="~301.600.0"),
    Dependency("GMP_jll"; compat="6.2.1"),
    Dependency("MPFR_jll"; compat="4.1.1"),
    BuildDependency("LLVMCompilerRT_jll"; platforms=[Platform("x86_64", "macos")]),
]

# C++20 coroutines, std::span and <bit>. The exported library uses a C ABI.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               preferred_gcc_version=v"12", julia_compat="1.10")
