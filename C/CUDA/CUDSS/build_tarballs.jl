using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch, os

include("../common.jl")

const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "CUDSS"
version = v"1.0.0"
# A new JLL version for the CUDA_Runtime_jll compat bound below, which a rebuild cannot add
ygg_version = v"1.0.2"
full_version = "1.0.0.35"

script = raw"""
mkdir -p ${libdir} ${prefix}/include

cd ${WORKSPACE}/srcdir
if [[ ${target} == *-linux-gnu ]]; then

    cd libcudss-*
    install_license LICENSE
    # Only the shared libraries; this skips libcudss_static.a and lib/cmake.
    mv lib/libcudss*.so* ${libdir}
    mv include/* ${prefix}/include

elif [[ ${target} == x86_64-w64-mingw32 ]]; then

    cd libcudss-*
    install_license LICENSE
    mkdir -p ${prefix}/lib
    mv lib/cudss*.lib ${prefix}/lib
    mv bin/cudss*.dll ${libdir}
    mv include/* ${prefix}/include

    # fixup
    chmod +x ${libdir}/*.dll
fi
"""

augment_platform_block = CUDA.augment

products = [
    LibraryProduct(["libcudss", "cudss64_$(version.major)"], :libcudss),
]

# The GNU OpenMP threading layer of cuDSS's multi-threaded mode. cuDSS loads it itself from the
# path given to `cudssSetThreadingLayer`, so the JLL only provides that path. Windows gets no
# product: its archive ships an MSVC OpenMP layer instead, which imports VCOMP140.DLL from the
# Visual C++ Redistributable.
linux_products = [
    products...,
    LibraryProduct("libcudss_mtlayer_gomp", :libcudss_mtlayer; dont_dlopen=true),
]

# libcudss 1.x also needs libnvrtc (and libnvrtc-builtins) at load time, next to
# libcublas. Both are provided by CUDA_Runtime_jll.
dependencies = [
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll", uuid="e66e0078-7015-5450-92f7-15fbd957f2ae"));
    # The first CUDA_Runtime_jll with `augment_dependent!`, which `CUDA.augment` hands the artifact
    # selection to. With an older one, the JLL selects no artifact.
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll", uuid="76a88914-d11a-5bdc-97e0-2f5a05c973a2");
                      compat=CUDA.runtime_compat)
]

builds = []
for cuda_version in [v"12", v"13"]
    if cuda_version == v"12"
        platforms = [Platform("x86_64", "linux"),
                     Platform("aarch64", "linux"; cuda_platform="jetson"),
                     Platform("aarch64", "linux"; cuda_platform="sbsa"),
                     Platform("x86_64", "windows")]
    elseif cuda_version == v"13"
        platforms = [Platform("x86_64", "linux"),
                     Platform("aarch64", "linux"),
                     Platform("x86_64", "windows")]
    end
    for platform in platforms
        augmented_platform = deepcopy(platform)
        augmented_platform["cuda"] = CUDA.platform(cuda_version)
        should_build_platform(triplet(augmented_platform)) || continue

        sources = get_sources("cudss", ["libcudss"]; version=version, platform=augmented_platform,
                              variant="cuda$(cuda_version.major)")

        push!(builds, (; platforms=[augmented_platform], sources,
                         products=Sys.islinux(platform) ? linux_products : products))
    end
end

# don't allow `build_tarballs` to override platform selection based on ARGS.
# we handle that ourselves by calling `should_build_platform`
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)

# `--register` should only be passed to the latest `build_tarballs` invocation
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)

for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, ygg_version, build.sources, script,
                   build.platforms, build.products, dependencies;
                   julia_compat="1.10", augment_platform_block, dont_dlopen=true, lazy_artifacts=true)
end
