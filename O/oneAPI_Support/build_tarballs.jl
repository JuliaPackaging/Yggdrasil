using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "msvc.jl"))

name = "oneAPI_Support"
version = v"0.12.1"

oneapi_jl = GitSource("https://github.com/JuliaGPU/oneAPI.jl",
                      "161590ec60652e76414df004b2d38f28b5c16c52")

# The oneAPI toolkit components, from Intel's conda channel. These are the packages that
# `dpcpp_linux-64=2026.2 mkl-devel-dpcpp=2026.2.2` resolve to, without the compiler itself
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
    ("intel-sycl-rt",       "2026.2.1-intel_990", "2adad39e2c186ff3c52fee0db971364a6c725c65f454bdc4fda64d2c4fd7ade5"),
    ("intel-cmplr-lib-ur",  "2026.2.1-intel_990", "dd26c5e04711bb2741a00b9abb0313424ca997529ae0923b7abfaea3af6170ce"),
    ("intel-cmplr-lib-rt",  "2026.2.1-intel_990", "e29e1526193fea698ea3c9122b79450deae0ddb398e6430df22455f28aa32e4e"),
    ("umf",                 "1.2.0-intel_116",    "c03620790e30221f2087fbc843c7a40c2bbe38c1c3ffb6b48b997b8607d1807b"),
    # oneMKL: headers, host libraries, and the SYCL domains that are wrapped
    ("mkl",                 "2026.2.2-intel_7",   "3334fae14991807a47e09dc2184004b9b22cd44d46b12aa6fa2b3a3d3b797122"),
    ("mkl-include",         "2026.2.2-intel_7",   "ceb93cd0c455cdc9ac7b58a3a77a3170eefd47710db38af8857cfe52a367656e"),
    ("onemkl-sycl-include", "2026.2.2-intel_7",   "73f31056f9a228906d0f7ada4172e77181c5f6fd8df32b73767bc97f7be24351"),
    ("onemkl-sycl-blas",    "2026.2.2-intel_7",   "765e9254bbde3fcf06f75f428c04591d84fcd9cceb7031b0a3af8ad7f6a0e8b8"),
    ("onemkl-sycl-lapack",  "2026.2.2-intel_7",   "4c02171d5435c70bf186cbd61ad85e85f8d946faaf1b0952a5a0c4635f6274db"),
    ("onemkl-sycl-sparse",  "2026.2.2-intel_7",   "d5a8f9bc4694852941d84d113b3e38243d250579af114e7ec21c9e41d9f24c1a"),
    ("onemkl-sycl-dft",     "2026.2.2-intel_7",   "6690fce4b30a5fa1d4d0eaae0f26a9cdf509d4817fca76126e3747b06d2a40e1"),
]

# The same versions for Windows (with other build numbers), plus the import libraries
# that linking needs there, and oneTBB with its thread composability manager, which
# oneMKL's Windows libraries import. Find them with `conda create` as above, with
# `--platform win-64` and `dpcpp_win-64=X.Y`.
conda_packages_windows = [
    ("intel-sycl-rt",       "2026.2.1-intel_991",      "4a6871b079710527bd07a6058eb1128a976c9b2648422e606ed6f7c81eeac8ea"),
    ("intel-cmplr-lib-ur",  "2026.2.1-intel_991",      "b6615892c4e5270225468fa5244523673aac552817efcd78d4e351572c084746"),
    ("intel-cmplr-lib-rt",  "2026.2.1-intel_991",      "f9ec4836078884e0dd156cee11576456056b9646f7acda8226a0271a88c52ba4"),
    ("umf",                 "1.2.0-intel_117",         "1c0b92114cc85ac834b232fa4b4276614965beb5ee53e0c0370c486b3674043d"),
    ("tcm",                 "1.6.0-intel_179",         "13615cd15684db06d3589ce8e56e058cf134ab0f07b4c3e2f1e54ef6f501db88"),
    ("tbb",                 "2023.3.0-vc14_intel_380", "7ef3fa70a589b249a6fdb1767714a7b8176e7e982263c87f1a2936e8266a3bae"),
    ("mkl",                 "2026.2.2-intel_6",        "9affed38f2164994093d2f14c39e8f4e1c9898d6a2705de931855ed76fb13828"),
    ("mkl-include",         "2026.2.2-intel_6",        "da9d5f6a1486fe33e76430e091cc3fabca3589ea1672a38b9dec67d1a806dee6"),
    ("mkl-devel",           "2026.2.2-intel_6",        "bb50cabeab561867c2eba78110524e4548d73bbfce0c02e81d673627b2d17e6c"),
    ("mkl-devel-dpcpp",     "2026.2.2-intel_6",        "cbbb6ae79fe4d9d0e8e2bd2f08cf8cf32c7adfd49fd9bc1cdd1f321258aea961"),
    ("onemkl-sycl-include", "2026.2.2-intel_6",        "6421a4c0fde4159f83c0b0fefdb9086aeb90b892f9f06319d0aae8b0a84a771a"),
    ("onemkl-sycl-blas",    "2026.2.2-intel_6",        "b51121e4d7d3dc56b00719f7edef5a6002a430f0d173982e8cc565326f392d4c"),
    ("onemkl-sycl-lapack",  "2026.2.2-intel_6",        "9b01053083c771ee813c4df90d6d5cda491db4e9323cb012c217de6325132ad5"),
    ("onemkl-sycl-sparse",  "2026.2.2-intel_6",        "fe254ed8eee46f893df009e0749381c0d173052418a7b19e6a09006ef82b0f51"),
    ("onemkl-sycl-dft",     "2026.2.2-intel_6",        "8cc0c37fc9368e7dc3947d0783a074bcfeb05305435bc2dee4291325483c2686"),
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
                   ur_adapter_level_zero.dll ur_adapter_level_zero_v2.dll \
                   mkl_sycl_blas.6.dll mkl_sycl_lapack.6.dll mkl_sycl_sparse.6.dll mkl_sycl_dft.6.dll \
                   mkl_core.3.dll mkl_sequential.3.dll mkl_tbb_thread.3.dll \
                   mkl_def.3.dll mkl_avx2.3.dll mkl_avx512.3.dll mkl_avx10.3.dll \
                   mkl_vml_def.3.dll mkl_vml_avx2.3.dll mkl_vml_avx512.3.dll mkl_vml_avx10.3.dll \
                   ${bindir}
else
    # the libraries we need at run time, keeping their symlinks
    mkdir -p ${libdir}
    for lib in sycl ur_loader ur_adapter_level_zero ur_adapter_level_zero_v2 umf \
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
# with each one's dependencies before it. The UR adapters and oneMKL's CPU-specific
# libraries are loaded by their users, from their own directory.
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
