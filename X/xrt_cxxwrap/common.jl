using BinaryBuilder, Pkg

# libjulia's platform/version helpers (libjulia_platforms, julia_versions)
include(joinpath(@__DIR__, "../../L/libjulia/common.jl"))

function build_xrt_cxxwrap(ARGS, version::VersionNumber)
    name = "xrt_cxxwrap"

    sources = [
        GitSource("https://github.com/pc2/XRT.jl.git",
                  "3592cc771d19687bca24512bf9e7ac614dedd4ae"),
    ]

    script = "XRT_VER_MM=$(version.major).$(version.minor)\n" * raw"""
cd ${WORKSPACE}/srcdir/XRT.jl
install_license LICENSE
cd deps/xrt_cxxwrap

cmake -S . -B build \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_PREFIX_PATH=${prefix} \
    -DJlCxx_DIR=${prefix}/lib/cmake/JlCxx \
    -DJulia_PREFIX=${prefix} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_CXX_STANDARD=17 \
    -DXILINX_XRT=${prefix} \
    -DLIB_UUID_DIR=${prefix} \
    -DLIB_BOOST_DIR=${prefix} \
    -DXRT_VERSION_NUMBER=${XRT_VER_MM}

VERBOSE=ON cmake --build build --config Release --target install -- -j${nproc}
"""

    platforms = vcat(libjulia_platforms.(julia_versions)...)
    filter!(p -> (Sys.islinux(p) && libc(p) == "glibc") || Sys.iswindows(p), platforms)
    filter!(p -> arch(p) == "x86_64", platforms)
    platforms = expand_cxxstring_abis(platforms)

    products = [
        LibraryProduct("libxrtwrap", :libxrtwrap),
    ]

    dependencies = [
        BuildDependency(PackageSpec(; name="libjulia_jll", version="1.11.6")),
        # Must match the CxxWrap version XRT.jl uses (0.17 <-> libcxxwrap_julia 0.14).
        # 0.14.12 is the first release with artifacts for every Julia in `julia_versions`
        # (1.10-1.15).
        Dependency("libcxxwrap_julia_jll"; compat="0.14.12"),
        Dependency("xrt_jll"; compat="~$(version.major).$(version.minor)"),
        Dependency("Libuuid_jll"; platforms=filter(Sys.islinux, platforms)),
        BuildDependency(PackageSpec(name="boost_jll", version="1.79.0")),
    ]

    build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
                   preferred_gcc_version=v"10", dont_dlopen=true, julia_compat=libjulia_julia_compat(julia_versions))
end
