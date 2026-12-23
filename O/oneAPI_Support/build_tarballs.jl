using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "msvc.jl"))

name = "oneAPI_Support"
version = v"0.13.0"

oneapi_jl = GitSource("https://github.com/JuliaGPU/oneAPI.jl",
                      "b623e466b97091d4fd95fd32f0366cf371af9941")

# The oneAPI toolkit components, from Intel's conda channel. These are the packages that
# `dpcpp_linux-64=2026.3 mkl-devel-dpcpp=2026.3.0` resolve to, without the compiler itself
# (the library is built with our own toolchain) and without the oneMKL domains that the
# wrappers don't use. To update, keep the versions in sync with oneAPI_Support_Headers_jll,
# and find the new builds and hashes with
#   conda create --dry-run --json -p /tmp/env --override-channels \
#         -c https://software.repos.intel.com/python/conda/ -c conda-forge \
#         dpcpp_linux-64=X.Y mkl-devel-dpcpp=X.Y.Z
# and the channel's repodata.json.
conda_packages = [
    # SYCL headers and runtime, Unified Runtime with its Level Zero adapters, and the
    # Intel compiler runtime libraries these depend on
    ("intel-sycl-rt",       "2026.3.0-intel_625", "b273a8a681f2583eaf0d8464f9e62669a8bd2f30301d7543dbe3265abcf531bf"),
    ("intel-cmplr-lib-ur",  "2026.3.0-intel_625", "bf7b7c75cdf79d11616b218875bc377162ba7b5c866f0939cb8decade31a5525"),
    ("intel-cmplr-lib-rt",  "2026.3.0-intel_625", "74eb368ecb09a69a7889a46cdc75229b8865404042efeeae1d5aafd4328ea77c"),
    ("umf",                 "1.3.0-intel_129",    "e339d9106bf5771aef8d9d9ed945dd1e3dc885d86c7f6ebd00814bb747f73ea1"),
    # oneMKL: headers, host libraries, and the SYCL domains that are wrapped
    ("mkl",                 "2026.3.0-intel_543",   "f68d11053d5e986752d55f2b72f9e9eb0e7566883f8ef18a3fb42225e1d83ae6"),
    ("mkl-include",         "2026.3.0-intel_543",   "97d961fc88e6409aea2d7d3056753356aacc3d0bbee7ad2acc0320e5fe2026da"),
    ("onemkl-sycl-include", "2026.3.0-intel_543",   "1233b37d94abbc83e87e40dea7d3bf36a06a4077242888ad61ee395b02237c55"),
    ("onemkl-sycl-blas",    "2026.3.0-intel_543",   "bfb811f8378a56104c27b3e78a1addffc04ced66ffc92d7146f6a7d06351c8ea"),
    ("onemkl-sycl-lapack",  "2026.3.0-intel_543",   "0a61de94ab7cce85da47fe2ce3960bb4902493d3db1fbe8f4a527c85b28ce357"),
    ("onemkl-sycl-sparse",  "2026.3.0-intel_543",   "951b72a010d12d617552792df0bea7a649fae1d96b63480214c644f7778ecdd2"),
    ("onemkl-sycl-dft",     "2026.3.0-intel_543",   "e77d613407957aa07b529bd6db3687ee6ae306526dca996d15ce42d1ebc407c7"),
]

# The same versions for Windows (with other build numbers), plus the import libraries
# that linking needs there, and oneTBB with its thread composability manager, which
# oneMKL's Windows libraries import. Find them with `conda create` as above, with
# `--platform win-64` and `dpcpp_win-64=X.Y`.
conda_packages_windows = [
    ("intel-sycl-rt",       "2026.3.0-intel_626",      "4ee1ae9bcf2a75ce3e9547139b5b1a81d14f71a8c20ba8cf567a3de486421635"),
    ("intel-cmplr-lib-ur",  "2026.3.0-intel_626",      "d36b8f870f5009dd99cfa4a07e509d8f345263ff91d3159bd1cd625c3b368ecf"),
    ("intel-cmplr-lib-rt",  "2026.3.0-intel_626",      "95353bacd625ddaf08a4ca25fd5c1cd04ee17447101ee83218d3504286ebd9cc"),
    ("umf",                 "1.3.0-intel_130",         "ca1671b02cfc533cdac0a209e95f1e428bc0143efdfa6c40dd6e6940a3ab9d20"),
    ("tcm",                 "1.6.0-intel_179",         "13615cd15684db06d3589ce8e56e058cf134ab0f07b4c3e2f1e54ef6f501db88"),
    ("tbb",                 "2023.3.0-vc14_intel_380", "7ef3fa70a589b249a6fdb1767714a7b8176e7e982263c87f1a2936e8266a3bae"),
    ("mkl",                 "2026.3.0-intel_544",        "1d1674b2f88159ee4cb8b8112dd61e29113493beb36c6fe121273c155b59a00f"),
    ("mkl-include",         "2026.3.0-intel_544",        "503545fb131ceabd78bd66b60471d1223a25ad4430c570ef8a12002582a9784e"),
    ("mkl-devel",           "2026.3.0-intel_544",        "61424bbae2dc01d0bb4edec06a2da710413b126016df847b66db488280be7aec"),
    ("mkl-devel-dpcpp",     "2026.3.0-intel_544",        "57cb1481d1707e61105e3132151b0b2f635422bf36630100ed5f6ffc53f5624b"),
    ("onemkl-sycl-include", "2026.3.0-intel_544",        "c469364bc725c442f35639d7f0f81c83f56c3ac93d37fd5c03b7646a900853b7"),
    ("onemkl-sycl-blas",    "2026.3.0-intel_544",        "92aa9820fbd8f163431c0f53a8a08b6d122d157005113c8c4845da2ea98f40e8"),
    ("onemkl-sycl-lapack",  "2026.3.0-intel_544",        "f14773e044f7b9dd0de8064713c139bebf7c23dcf8998a71ac17dcc4819ae18c"),
    ("onemkl-sycl-sparse",  "2026.3.0-intel_544",        "4fffc0d15365205e725ab6014f5a51a04fd96bc9e7bbf4f951105430ef051182"),
    ("onemkl-sycl-dft",     "2026.3.0-intel_544",        "2abbb8c94377713e558540a111a2797bc3a93e12a72e34099136a34a2fede182"),
]

conda_sources(subdir, packages) =
    [FileSource("https://software.repos.intel.com/python/conda/$subdir/$pkg-$build.conda",
                sha256; filename="$pkg.conda")
     for (pkg, build, sha256) in packages]

sources = [
    oneapi_jl;
    conda_sources("linux-64", conda_packages)
]

sources_windows = [
    oneapi_jl;
    conda_sources("win-64", conda_packages_windows);
    MSVC.sources()
]

script = raw"""
cd ${WORKSPACE}/srcdir

# a .conda package is a zip file holding a zstd-compressed tarball with the contents
mkdir -p oneapi
for package in *.conda; do
    unzip -q -o ${package} 'pkg-*.tar.zst' -d ${package%.conda}
    LD_LIBRARY_PATH=${host_libdir} ${host_bindir}/zstd -dc ${package%.conda}/pkg-*.tar.zst | tar -x -C oneapi
    # the packages ship their license and third-party notices in info/licenses, which we
    # keep apart
    mv oneapi/info/licenses/license.txt oneapi/info/licenses/tpp.txt ${package%.conda}/
done

if [[ "${target}" == *-mingw* ]]; then
    oneapi=${WORKSPACE}/srcdir/oneapi/Library
    export CXXFLAGS="${CXXFLAGS} -I${oneapi}/include -I${includedir} -DSYCL_DISABLE_FSYCL_SYCLHPP_WARNING"
    export LDFLAGS="${LDFLAGS} /libpath:${oneapi}/lib"

    cd oneAPI.jl/deps
    cmake -B build -S . -GNinja \
          -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
          -DCMAKE_BUILD_TYPE=Release \
          -DCMAKE_INSTALL_PREFIX=${prefix}
    ninja -C build -j ${nproc} install

    # the libraries we need at run time; see the Windows products for how they're loaded.
    # Hwloc_jll provides libhwloc-15.dll, so we don't ship Intel's copy.
    cd ${oneapi}/bin
    install -m 755 libmmd.dll umf.dll tcm.dll tbb12.dll \
                   sycl9.dll ur_win_proxy_loader.dll \
                   mkl_sycl_blas.6.dll mkl_sycl_lapack.6.dll mkl_sycl_sparse.6.dll mkl_sycl_dft.6.dll \
                   mkl_core.3.dll mkl_sequential.3.dll mkl_tbb_thread.3.dll \
                   mkl_def.3.dll mkl_avx2.3.dll mkl_avx512.3.dll mkl_avx10.3.dll \
                   mkl_vml_def.3.dll mkl_vml_avx2.3.dll mkl_vml_avx512.3.dll mkl_vml_avx10.3.dll \
                   ${bindir}
else
    # the libraries we need at run time, keeping their symlinks. Since 2026.3, the Level
    # Zero adapter is part of the UR loader (on Windows, of the SYCL library).
    mkdir -p ${libdir}
    for lib in sycl ur_loader umf \
               svml irng imf intlc \
               mkl_sycl_blas mkl_sycl_lapack mkl_sycl_sparse mkl_sycl_dft \
               mkl_core mkl_intel_ilp64 mkl_sequential mkl_def mkl_avx2 mkl_avx512 mkl_avx10; do
        cp -av oneapi/lib/lib${lib}.so* ${libdir}
    done
    rm -f ${libdir}/*-gdb.py

    cd oneAPI.jl/deps
    cmake -B build -S . -GNinja \
          -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
          -DCMAKE_BUILD_TYPE=RelWithDebInfo \
          -DCMAKE_INSTALL_PREFIX=${prefix} \
          -DCMAKE_CXX_FLAGS="-isystem ${WORKSPACE}/srcdir/oneapi/include" \
          -DCMAKE_SHARED_LINKER_FLAGS="-L${libdir}"
    ninja -C build -j ${nproc} install
fi

# the toolkit's components are distributed under different licenses: the compiler
# runtime and Unified Runtime packages under the EULA, oneMKL (and on Windows oneTBB and
# TCM) under the Simplified Software License, UMF under Apache 2.0. Each of those
# components comes with its own notices for the third-party code it contains.
cd ${WORKSPACE}/srcdir
cp intel-sycl-rt/license.txt Intel-EULA-Developer-Tools.txt
cp mkl/license.txt Intel-Simplified-Software-License.txt
cp umf/license.txt UMF-Apache-2.0.txt
cp intel-sycl-rt/tpp.txt third-party-programs-compiler-runtime.txt
cp mkl/tpp.txt third-party-programs-oneMKL.txt
cp umf/tpp.txt third-party-programs-UMF.txt
install_license oneAPI.jl/LICENSE.md Intel-EULA-Developer-Tools.txt \
                Intel-Simplified-Software-License.txt UMF-Apache-2.0.txt \
                third-party-programs-*.txt
if [[ "${target}" == *-mingw* ]]; then
    cp tbb/tpp.txt third-party-programs-oneTBB.txt
    cp tcm/tpp.txt third-party-programs-TCM.txt
    install_license third-party-programs-oneTBB.txt third-party-programs-TCM.txt
fi
"""

# The library only exposes a C interface, so the C++ string ABI doesn't matter. Intel's
# libraries use the C++11 one.
platforms = [Platform("x86_64", "linux"; libc="glibc", cxxstring_abi="cxx11")]
platforms_windows = [Platform("x86_64", "windows")]

# The products that we will ensure are always built
products = [
    LibraryProduct(["liboneapi_support"], :liboneapi_support),
]

# Intel's Windows DLLs resolve their imports only against modules that are already
# loaded and the system directories, not the directory they are in. So every DLL that
# the support library needs is a product, and they're listed (and loaded by the JLL)
# with each one's dependencies before it. oneMKL's CPU-specific libraries are loaded by
# their users, from their own directory.
products_windows = [
    LibraryProduct("libmmd", :libmmd),
    LibraryProduct("umf", :libumf),
    LibraryProduct("tcm", :libtcm),
    LibraryProduct("tbb12", :libtbb),
    LibraryProduct("mkl_core.3", :libmkl_core),
    LibraryProduct("mkl_sequential.3", :libmkl_sequential),
    LibraryProduct("mkl_tbb_thread.3", :libmkl_tbb_thread),
    LibraryProduct("ur_win_proxy_loader", :libur_win_proxy_loader),
    LibraryProduct("sycl9", :libsycl),
    LibraryProduct("mkl_sycl_blas.6", :libmkl_sycl_blas),
    LibraryProduct("mkl_sycl_lapack.6", :libmkl_sycl_lapack),
    LibraryProduct("mkl_sycl_sparse.6", :libmkl_sycl_sparse),
    LibraryProduct("mkl_sycl_dft.6", :libmkl_sycl_dft),
    LibraryProduct("liboneapi_support", :liboneapi_support),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    HostBuildDependency("Zstd_jll"),
    BuildDependency("oneAPI_Level_Zero_Headers_jll"),
    # included by the SYCL headers
    BuildDependency("OpenCL_Headers_jll"),
    # on Windows, the GPU driver installs the Level Zero loader
    Dependency("oneAPI_Level_Zero_Loader_jll"; compat="1.32", platforms),
    # libumf, and on Windows TCM; 2.5 is the oldest that has all the symbols they import
    Dependency("Hwloc_jll"; compat="2.5"),
    RuntimeDependency("MSVCRuntime_jll"; compat="14.51.36247", platforms=platforms_windows),
]

# Intel's Windows libraries expose the MSVC C++ ABI.
builds = [
    (; platforms, sources, script, products, kwargs=(; preferred_gcc_version=v"8")),
    (; platforms=platforms_windows, sources=sources_windows, script=MSVC.setup * script,
       products=products_windows, kwargs=(; preferred_llvm_version=MSVC.llvm_version)),
]
filter!(build -> any(should_build_platform.(triplet.(build.platforms))), builds)

# don't let `build_tarballs` select platforms from ARGS, which would build every requested
# platform in each call, and only pass `--register` to the last call
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> !startswith(arg, "--register"), non_platform_ARGS)

for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, build.script, build.platforms, build.products,
                   dependencies; julia_compat="1.10", build.kwargs...)
end
