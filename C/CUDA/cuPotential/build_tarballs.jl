using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "cuPotential"
version = v"0.3.5"

# proprietary; NVIDIA publishes only binaries
sources = [
    ArchiveSource("https://github.com/NVIDIA/cuPotential/releases/download/v$(version)/" *
                  "cupo-$(version)%2Bcuda_13.4.sm_75_80_86_89_90_100_103_120.ge7cfd685.tar.gz",
                  "b4606c30c0714b965353d601a8643b18591cf4508cea5ce53321520dfdb153e9"),
]

script = raw"""
mkdir -pv ${libdir} ${includedir} ${prefix}/share/cupo

cd ${WORKSPACE}/srcdir/cupo-*
install_license build/third_party/*

mv -v build/libcupo.so* ${libdir}
mv -v include/* ${includedir}
# LTO-IR of the device-side splitting and spreading functions (`cupo/math`), for
# consumers that link them into their own kernels
mv -v build/ltoir ${prefix}/share/cupo
# records the supported CUDA and cuFFT range (13.4-13.5, cuFFT 12.4-12.5)
mv -v build/runtime_build.json ${prefix}/share/cupo
"""

augment_platform_block = CUDA.augment

products = [
    # links libcuda; opened on the first ccall, so the JLL imports without a driver
    LibraryProduct("libcupo", :libcupo; dont_dlopen=true),
]

dependencies = [
    # `CUDA.augment` needs CUDA_Runtime_jll's `augment_dependent!`
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat),
    # libnvrtc, libnvJitLink; same lower bound as CUDA_Runtime_jll's
    RuntimeDependency(PackageSpec(name="CUDA_Compiler_jll"); compat="0.6.4"),
    RuntimeDependency(PackageSpec(name="CompilerSupportLibraries_jll",
                                  uuid="e66e0078-7015-5450-92f7-15fbd957f2ae");
                      compat="1.0.5"),
]

# NVIDIA only releases x86_64 Linux binaries
platforms = [Platform("x86_64", "linux")]

builds = []
# built against CUDA 13.4 (cuFFT 12.4); upstream supports up to 13.5
# (build/runtime_build.json), but the tag also matches newer CUDA 13
for cuda_version in [v"13.4"], platform in platforms
    augmented_platform = deepcopy(platform)
    augmented_platform["cuda"] = CUDA.platform(cuda_version)
    should_build_platform(triplet(augmented_platform)) || continue

    push!(builds, (; platforms=[augmented_platform]))
end

# don't allow `build_tarballs` to override platform selection based on ARGS.
# we handle that ourselves by calling `should_build_platform`
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)

# `--register` should only be passed to the latest `build_tarballs` invocation
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)

for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, sources, script,
                   build.platforms, products, dependencies;
                   julia_compat="1.10", augment_platform_block,
                   # the build host has no CUDA libraries
                   lazy_artifacts=true, dont_dlopen=true)
end
