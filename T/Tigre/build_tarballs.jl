# build_tarballs.jl
# BinaryBuilder.jl recipe for Tigre_jll (libtigre)

using BinaryBuilder
using Base.BinaryPlatforms: arch, libc, os, triplet

include("../../fancy_toys.jl")
include("../../platforms/cuda.jl")

name = "Tigre"
version = v"3.3.1"

sources = [
    GitSource(
        "https://github.com/CERN/TIGRE.git",
        "9341da7bcc21089a0483d40b8ad103836bd3c318";
        tag = "v$(version)",
    ),
    DirectorySource(joinpath(@__DIR__, "bundled")),
]

# Bash script executed inside BinaryBuilder sandbox
script = raw"""
cd ${WORKSPACE}/srcdir/TIGRE

# Upstream mixes CRLF and LF. The Julia bridge patch expects LF.
find Common/CUDA -type f -exec dos2unix {} +
atomic_patch -p1 "${WORKSPACE}/srcdir/patches/0001-julia-error-bridge.patch"

COMMON_DIR="Common/CUDA"

# Build the C/CUDA core and Julia C ABI without the Python or MATLAB frontends.
UPSTREAM_SOURCES=(
    "${COMMON_DIR}/projection.cpp"
    "${COMMON_DIR}/TIGRE_common.cpp"
    "${COMMON_DIR}/GpuIds.cpp"
    "${COMMON_DIR}/gpuUtils.cu"
    "${COMMON_DIR}/Siddon_projection.cu"
    "${COMMON_DIR}/Siddon_projection_parallel.cu"
    "${COMMON_DIR}/ray_interpolated_projection.cu"
    "${COMMON_DIR}/ray_interpolated_projection_parallel.cu"
    "${COMMON_DIR}/voxel_backprojection.cu"
    "${COMMON_DIR}/voxel_backprojection2.cu"
    "${COMMON_DIR}/voxel_backprojection_parallel.cu"
    "${COMMON_DIR}/GD_TV.cu"
    "${COMMON_DIR}/GD_AwTV.cu"
    "${COMMON_DIR}/tv_proximal.cu"
    "${COMMON_DIR}/PICCS.cu"
)

WRAPPER_SOURCES=(
    "${WORKSPACE}/srcdir/wrapper/src/tigre_julia_runtime.cpp"
    "${WORKSPACE}/srcdir/wrapper/src/tigre_julia_shim.cpp"
)


CUDA_HOME="${prefix}/cuda"
NVCC="${CUDA_HOME}/bin/nvcc"

INCLUDE_FLAGS=(
    "-I${COMMON_DIR}"
    "-I${WORKSPACE}/srcdir/wrapper/include"
    "-I${CUDA_HOME}/include"
    "-I${prefix}/include"
)

LIB_FLAGS=(
    "-L${CUDA_HOME}/lib64"
    "-L${CUDA_HOME}/lib"
    "-L${libdir}"
    "-lcudart"
)

mkdir -pv "${libdir}"
objects=()
for source in "${UPSTREAM_SOURCES[@]}" "${WRAPPER_SOURCES[@]}"; do
    object="${WORKSPACE}/$(basename "${source}").o"
    "${NVCC}" -c -O3 --std=c++14 -Xcompiler=-fPIC -DIS_FOR_JULIA_TIGRE \
        "${INCLUDE_FLAGS[@]}" "${ARCH_FLAGS[@]}" "${source}" -o "${object}"
    objects+=("${object}")
done

# The shared projector helpers have several strong definitions. Keep the ray
# interpolated definitions for cross-file calls and localize the other copies.
"${target}-objcopy" --localize-symbol=_Z15checkFreeMemoryRK6GpuIdsPm "${WORKSPACE}/GD_TV.cu.o"
"${target}-objcopy" --localize-symbol=_Z12freeGeoArrayjP8Geometry \
    --localize-symbol=_Z15checkFreeMemoryRK6GpuIdsPm "${WORKSPACE}/voxel_backprojection.cu.o"
# Keep each multiplyArrayScalar launch and its registration in its own object.
for source in GD_TV.cu tv_proximal.cu; do
    "${target}-objcopy" --localize-symbol=_Z19multiplyArrayScalarPffm \
        --localize-symbol=_Z41__device_stub__Z19multiplyArrayScalarPffmPffm "${WORKSPACE}/${source}.o"
done
"${target}-objcopy" --localize-symbol=_Z15checkFreeMemoryRK6GpuIdsPm "${WORKSPACE}/tv_proximal.cu.o"

library="${libdir}/libtigre.${dlext}"
"${NVCC}" --shared --cudart shared -Xlinker=-z,defs \
    "-Xlinker=--version-script=${WORKSPACE}/srcdir/libtigre.map" \
    "${ARCH_FLAGS[@]}" "${objects[@]}" "${LIB_FLAGS[@]}" -o "${library}"
"${target}-nm" -D --defined-only -P "${library}" > "${WORKSPACE}/libtigre.exports"
awk '$2 ~ /^[TW]$/ {print $1}' "${WORKSPACE}/libtigre.exports" | sort > "${WORKSPACE}/libtigre.actual"
awk '$1 ~ /^tigre_julia_/ {sub(/;$/, "", $1); print $1}' \
    "${WORKSPACE}/srcdir/libtigre.map" | sort > "${WORKSPACE}/libtigre.expected"
diff -u "${WORKSPACE}/libtigre.expected" "${WORKSPACE}/libtigre.actual"

install_license LICENSE.txt
install_license "${WORKSPACE}/srcdir/LICENSE"
"""

# Products: exported shared library
products = [
    LibraryProduct("libtigre", :libtigre),
]

# Keep the existing CUDA 12/13 coverage: newer SDKs add GPU architectures.
# This build invokes native nvcc and has been validated only on x86_64 Linux.
platforms = CUDA.supported_platforms(; min_version = v"12.0", max_version = v"13.5.999")
filter!(p -> arch(p) == "x86_64" && os(p) == "linux" && libc(p) == "glibc", platforms)

# Link cudart dynamically. CUDA_SDK_jll already supplies libcudadevrt for
# nvcc's implicit device link, so CUDA_SDK_static_jll is unnecessary.
deps = BinaryBuilder.AbstractDependency[
    Dependency("CompilerSupportLibraries_jll"; compat = "1.0.5");
    CUDA.required_dependencies(platforms; static_sdk=false)
]

# Options use --option=value so the positional argument is only the triplet list.
build_args = filter(arg -> startswith(arg, "--"), ARGS)
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    platform_script = "ARCH_FLAGS=($(CUDA.cuda_gpu_archs_nvcc(platform)))\n" * script

    build_tarballs(
        build_args,
        name,
        version,
        sources,
        platform_script,
        [platform],
        products,
        deps;
        lazy_artifacts = true,
        julia_compat = "1.10",
        augment_platform_block = CUDA.augment,
        dont_dlopen = true,
        # BinaryBuilder's default GCC 4.8.5 makes nvcc ignore --std=c++14.
        # GCC 10 is verified with both CUDA 12 and CUDA 13.
        preferred_gcc_version = v"10",
    )
end
