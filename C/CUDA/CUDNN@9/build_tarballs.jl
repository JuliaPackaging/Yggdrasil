using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch, os

include("../common.jl")

const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "CUDNN"
version = v"9.29.0"

script = raw"""
mkdir -p ${libdir} ${prefix}/include

cd ${WORKSPACE}/srcdir
if [[ ${target} == *-linux-gnu ]]; then
    cd cudnn*
    find .

    install_license LICENSE

    mv lib/*.so* ${libdir}
    mv include/* ${prefix}/include
elif [[ ${target} == x86_64-w64-mingw32 ]]; then
    cd cudnn*
    find .

    install_license LICENSE

    mv bin/x64/* ${libdir}
    mv include/* ${prefix}/include

    mv ../dll_x64/zlibwapi.dll ${libdir}

    # fixup
    chmod +x ${libdir}/*.dll
fi
"""

augment_platform_block = CUDA.augment

products = [
    # declarative API
    LibraryProduct(["libcudnn_graph", "cudnn_graph64_$(version.major)"], :libcudnn_graph),

    # legacy imperative APIs
    LibraryProduct(["libcudnn_cnn", "cudnn_cnn64_$(version.major)"], :libcudnn_cnn),
    LibraryProduct(["libcudnn_ops", "cudnn_ops64_$(version.major)"], :libcudnn_ops),
    LibraryProduct(["libcudnn_adv", "cudnn_adv64_$(version.major)"], :libcudnn_adv),

    # shim layer
    LibraryProduct(["libcudnn", "cudnn64_$(version.major)"], :libcudnn),

    # internal libraries that need to be available: cuDNN loads these at run time by
    # bare name, which on Windows only resolves if the library has already been loaded
    # into the process (the graph DLL uses `LoadLibrary` without a search path).
    LibraryProduct(["libcudnn_engines_precompiled", "cudnn_engines_precompiled64_$(version.major)"], :libcudnn_engines_precompiled),
    LibraryProduct(["libcudnn_heuristic", "cudnn_heuristic64_$(version.major)"], :libcudnn_heuristic),
    LibraryProduct(["libcudnn_engines_runtime_compiled", "cudnn_engines_runtime_compiled64_$(version.major)"], :libcudnn_engines_runtime_compiled),
    LibraryProduct(["libcudnn_engines_tensor_ir", "cudnn_engines_tensor_ir64_$(version.major)"], :libcudnn_engines_tensor_ir),
    LibraryProduct(["libcudnn_ext", "cudnn_ext64_$(version.major)"], :libcudnn_ext),
]

# The first CUDA_Runtime_jll with `augment_dependent!`, which `CUDA.augment` hands the artifact
# selection to. With an older one, the JLL selects no artifact.
dependencies = [RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat)]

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

        source_platform = deepcopy(augmented_platform)
        if cuda_version == v"12" && arch(source_platform) == "aarch64"
            # cuDNN 9.24 supports Jetson, but the redist server only publishes
            # a linux-sbsa archive for CUDA 12 aarch64.
            source_platform["cuda_platform"] = "sbsa"
        end

        sources = get_sources("cudnn", ["cudnn"]; version, platform=source_platform,
                               variant="cuda$(cuda_version.major)")

        if platform == Platform("x86_64", "windows")
            push!(sources,
                ArchiveSource("http://www.winimage.com/zLibDll/zlib123dllx64.zip",
                                "fd324c6923aa4f45a60413665e0b68bb34a7779d0861849e02d2711ff8efb9a4"))
        end

        push!(builds, (; platforms=[augmented_platform], sources))
    end
end

# don't allow `build_tarballs` to override platform selection based on ARGS.
# we handle that ourselves by calling `should_build_platform`
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)

# `--register` should only be passed to the latest `build_tarballs` invocation
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)

for (i,build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, script,
                   build.platforms, products, dependencies;
                   julia_compat="1.6", augment_platform_block, dont_dlopen=true)
end

# bump
