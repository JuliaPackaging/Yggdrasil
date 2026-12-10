using BinaryBuilder, Pkg

name = "oneAPI_Support"
version = v"0.12.0"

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

sources = [
    GitSource("https://github.com/JuliaGPU/oneAPI.jl",
              "5ce9046df9592d289c2660df45d2e6ea4920fed8");
    [FileSource("https://software.repos.intel.com/python/conda/linux-64/$pkg-$build.conda",
                sha256; filename="$pkg.conda")
     for (pkg, build, sha256) in conda_packages]
]

script = raw"""
cd ${WORKSPACE}/srcdir

# a .conda package is a zip file holding a zstd-compressed tarball with the contents
mkdir -p oneapi
for package in *.conda; do
    unzip -q -o ${package} 'pkg-*.tar.zst' -d ${package%.conda}
    LD_LIBRARY_PATH=${host_libdir} ${host_bindir}/zstd -dc ${package%.conda}/pkg-*.tar.zst | tar -x -C oneapi
    # the packages ship their license as info/licenses/license.txt, which we keep apart
    mv oneapi/info/licenses/license.txt ${package%.conda}/license.txt
done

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

# the toolkit's components are distributed under different licenses
cd ${WORKSPACE}/srcdir
cp intel-sycl-rt/license.txt Intel-EULA-Developer-Tools.txt
cp mkl/license.txt Intel-Simplified-Software-License.txt
cp umf/license.txt UMF-Apache-2.0.txt
install_license oneAPI.jl/LICENSE.md Intel-EULA-Developer-Tools.txt \
                Intel-Simplified-Software-License.txt UMF-Apache-2.0.txt
"""

# The library only exposes a C interface, so the C++ string ABI doesn't matter. Intel's
# libraries use the C++11 one.
platforms = [Platform("x86_64", "linux"; libc="glibc", cxxstring_abi="cxx11")]

# The products that we will ensure are always built
products = [
    LibraryProduct(["liboneapi_support"], :liboneapi_support),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    HostBuildDependency("Zstd_jll"),
    BuildDependency("oneAPI_Level_Zero_Headers_jll"),
    # included by the SYCL headers
    BuildDependency("OpenCL_Headers_jll"),
    Dependency("oneAPI_Level_Zero_Loader_jll"),
    # libumf
    Dependency("Hwloc_jll"),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               preferred_gcc_version=v"8", julia_compat="1.10")
