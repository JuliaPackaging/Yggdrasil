using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch, libc

include("../common.jl")

const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))

name = "libmathdx"
version = v"0.5.0"

# libmathdx comes with the C headers in its own redist, and with the MathDx Tile libraries,
# the `.tilelib` plugins that tileiras links into Tile IR kernels, in the mathdx-tile one.
script = raw"""
cd ${WORKSPACE}/srcdir
install_license mathdx_tile-*-archive/LICENSE
install -Dvm 644 libmathdx-*-archive/include/* -t ${includedir}

cd mathdx_tile-*-archive
if [[ ${target} == *-mingw32 ]]; then
    install -Dvm 755 bin/x64/mathdx64_*.dll bin/x64/*.tilelib -t ${libdir}
else
    install -Dvm 755 lib/libmathdx.so.0 lib/*.tilelib -t ${libdir}
fi
"""

# NVIDIA's binaries are built for glibc Linux on x86_64 and aarch64, and for Windows on x86_64
# and arm64 (which BinaryBuilder doesn't support).
platforms = filter(supported_platforms()) do p
    if Sys.islinux(p)
        libc(p) == "glibc" && arch(p) in ("x86_64", "aarch64")
    else
        Sys.iswindows(p) && arch(p) == "x86_64"
    end
end

# All of them need CUDA 13's NVRTC, which is left to the user: the tile libraries are loaded by
# the tileiras process, which finds NVRTC next to itself, e.g. in CUDA_Compiler_jll. That is
# also why the JLL selects no CUDA version: the tile libraries of MathDx 0.5 work with the
# tileiras of CUDA 13.5, whichever installation it comes from.
products = [
    LibraryProduct(["libmathdx", "mathdx64_$(version.major)"], :libmathdx; dont_dlopen=true),
    FileProduct("\${libdir}/cublasdx.tilelib", :cublasdx_tilelib),
    FileProduct("\${libdir}/cufftdx.tilelib", :cufftdx_tilelib),
    FileProduct("\${libdir}/cusolverdx.tilelib", :cusolverdx_tilelib),
    FileProduct("\${libdir}/nvcompdx.tilelib", :nvcompdx_tilelib),
]

dependencies = Dependency[]

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue

    # `get_sources` needs the CUDA major to choose between NVIDIA's aarch64 platforms
    source_platform = deepcopy(platform)
    source_platform["cuda"] = "13"
    sources = [get_sources("libmathdx", ["libmathdx"]; version, platform=source_platform)...,
               get_sources("mathdx-tile", ["mathdx_tile"]; version, platform=source_platform)...]

    push!(builds, (; platforms=[platform], sources))
end

# don't allow `build_tarballs` to override platform selection based on ARGS.
# we handle that ourselves by calling `should_build_platform`
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)

# `--register` should only be passed to the latest `build_tarballs` invocation
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)

for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, script,
                   build.platforms, products, dependencies;
                   julia_compat="1.10")
end
