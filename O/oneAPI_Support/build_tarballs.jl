using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))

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

# Intel's Windows libraries are C++ libraries for the MSVC ABI, so the support library
# has to be compiled for that ABI too: with clang-cl, against Microsoft's C++ standard
# library, C runtime and Windows SDK. The recipe doesn't redistribute those headers and
# import libraries: it downloads them from Microsoft at build time and only uses them during
# the build, none of them are installed into the tarball, and at run time the library uses
# the MSVC runtime from MSVCRuntime_jll. The payloads are what `xwin`
# (https://github.com/Jake-Shadle/xwin), which we use to unpack them, selects from the
# Visual Studio 17.14 channel (https://aka.ms/vs/17/release/channel): the MSVC 14.44 CRT
# and Windows SDK 10.0.26100. To update, run
#   xwin --accept-license --manifest <channel> download
# with a newer channel manifest, and take the URLs and hashes of the files in its cache
# from the channel's VisualStudio.vsman. Each payload is given as its path in xwin's
# download cache.
const vs = "https://download.visualstudio.microsoft.com/download/pr"
const sdk = "$vs/8d9439fc-b60d-44e9-88b6-bae33b111f88/Win11Sdk/Sept2026Servicing26100/WindowsSDK261009457/Installers"
msvc_payloads = [
    # the Visual Studio manifest that the channel manifest refers to
    ("pkg_manifest_f026598c793676fad0c8dfd413108f108123689687c6f04063d6d8119c11bcb4.vsman",
     "$vs/818333a1-5ddd-4c7f-90ab-8c5c9d9fe944/f026598c793676fad0c8dfd413108f108123689687c6f04063d6d8119c11bcb4/VisualStudio.vsman",
     "bd78f6c7cb9edc1e9247ef071a42c47fb0a5fe5c5636a118744c8388d801dae1"),
    ("Microsoft.VC.14.44.17.14.CRT.Headers.base.vsix",
     "$vs/c610cd8c-801b-44b8-a80a-82cc382aeb43/852382a9aa73502b7849c1bcadfb603ba7175c4e8b60e6aba03c7de711d4ece5/Microsoft.VC.14.44.17.14.CRT.Headers.base.vsix",
     "852382a9aa73502b7849c1bcadfb603ba7175c4e8b60e6aba03c7de711d4ece5"),
    ("Microsoft.VC.14.44.17.14.CRT.x64.Desktop.base.vsix",
     "$vs/67cf767c-5e71-47c2-a54a-cd5631e28942/f01f701a7bcd9587a340898c851424f6a52bb913a70c185ff0d5bf0288c5831a/Microsoft.VC.14.44.17.14.CRT.x64.Desktop.base.vsix",
     "f01f701a7bcd9587a340898c851424f6a52bb913a70c185ff0d5bf0288c5831a"),
    ("Microsoft.VC.14.44.17.14.CRT.x64.Store.base.vsix",
     "$vs/67cf767c-5e71-47c2-a54a-cd5631e28942/9135b03c0df53c7a0aa9bef7230a1c2ff4263a0ee7baa7e419d034f484f6bb56/Microsoft.VC.14.44.17.14.CRT.x64.Store.base.vsix",
     "9135b03c0df53c7a0aa9bef7230a1c2ff4263a0ee7baa7e419d034f484f6bb56"),
    ("Win11SDK_10.0.26100_headers.msi",
     "$sdk/Windows%20SDK%20Desktop%20Headers%20x86-x86_en-us.msi",
     "a5eb35e4e836294000a72d92d18bb974de35441b1ba6ef6ff3e6a35fb39c702f"),
    ("Win11SDK_10.0.26100_headers/07a57cdb41ba28cced14005f087267be.cab",
     "$sdk/07a57cdb41ba28cced14005f087267be.cab",
     "1ce4cd97ce82e7b00882deb7b0e1e57399ec6f432ed08d84ae3caca1945aeccd"),
    ("Win11SDK_10.0.26100_headers/2e876dd22fa5e6785f137e3422dd50ec.cab",
     "$sdk/2e876dd22fa5e6785f137e3422dd50ec.cab",
     "e1b42d05fb550f843ef12767dacea7e4c1056de690202cf645d28b5b1ffdb352"),
    ("Win11SDK_10.0.26100_headers/4fe4c8b88812f5339018c0eef95acdb9.cab",
     "$sdk/4fe4c8b88812f5339018c0eef95acdb9.cab",
     "10f4d14676576f731cd9841be48b7dd1a468f087399c84da22fcf4d011aa35aa"),
    ("Win11SDK_10.0.26100_libs_x86_64.msi",
     "$sdk/Windows%20SDK%20Desktop%20Libs%20x64-x86_en-us.msi",
     "07b8711bd09a5d393b44acd893c5a4fb22fb5b209b537fe955d9e4eaa78e1cb5"),
    ("Win11SDK_10.0.26100_libs_x86_64/58314d0646d7e1a25e97c902166c3155.cab",
     "$sdk/58314d0646d7e1a25e97c902166c3155.cab",
     "5af04452d9edf7222379c4e4c921c8fb5b44432768ee6250160b817efe151a79"),
    ("Win11SDK_10.0.26100_store_headers.msi",
     "$sdk/Windows%20SDK%20for%20Windows%20Store%20Apps%20Headers-x86_en-us.msi",
     "f03974f3b8ab3539b7242a8b97b2b75faf777685eb507c0bf26b5e45638e65e1"),
    ("Win11SDK_10.0.26100_store_headers/766c0ffd568bbb31bf7fb6793383e24a.cab",
     "$sdk/766c0ffd568bbb31bf7fb6793383e24a.cab",
     "b48082170e255d12da08a2ad924cbc0ad165e748bf0ff3f294760ef0f7c02499"),
    ("Win11SDK_10.0.26100_store_headers/8125ee239710f33ea485965f76fae646.cab",
     "$sdk/8125ee239710f33ea485965f76fae646.cab",
     "651a4af712b84feb5ed1e6d49e2e5e7ab24cc4e1395922840a950c21a90dcd7b"),
    ("Win11SDK_10.0.26100_store_headers/c0aa6d435b0851bf34365aadabd0c20f.cab",
     "$sdk/c0aa6d435b0851bf34365aadabd0c20f.cab",
     "ef6463de6a8620229c66a6d31437cdf881efc6e4862a1f9da0976268e4e89436"),
    ("Win11SDK_10.0.26100_store_headers_onecoreuap.msi",
     "$sdk/Windows%20SDK%20for%20Windows%20Store%20Apps%20Headers%20OnecoreUap-x86_en-us.msi",
     "000706c5007e2427b9b1b6ced1fa21851e17ee53434bdb9897aa46565d172eed"),
    ("Win11SDK_10.0.26100_store_headers_onecoreuap/e89e3dcbb016928c7e426238337d69eb.cab",
     "$sdk/e89e3dcbb016928c7e426238337d69eb.cab",
     "7981480b62cab7b75f8827cc92e4a53ecb39fe2abbde30fd76ac24a7f80c4bb6"),
    ("Win11SDK_10.0.26100_store_libs.msi",
     "$sdk/Windows%20SDK%20for%20Windows%20Store%20Apps%20Libs-x86_en-us.msi",
     "6e178ba010e8217ec34bedd636190e2b1eacc17c49029989a447b1a1cbc7ac72"),
    ("Win11SDK_10.0.26100_store_libs/05047a45609f311645eebcac2739fc4c.cab",
     "$sdk/05047a45609f311645eebcac2739fc4c.cab",
     "73da9b2dba27bdcc4dc3edb93c6d3b2d9105507628a941e4566f9d7fd68a9d85"),
    ("Win11SDK_10.0.26100_store_libs/13d68b8a7b6678a368e2d13ff4027521.cab",
     "$sdk/13d68b8a7b6678a368e2d13ff4027521.cab",
     "e748753d8a519dab087464334f029faead4529ae76e6a83bf9bcf19b551b5321"),
    ("Win11SDK_10.0.26100_store_libs/463ad1b0783ebda908fd6c16a4abfe93.cab",
     "$sdk/463ad1b0783ebda908fd6c16a4abfe93.cab",
     "a3f558196dced66916937dd4011780ebf066027a29e2263750b205e550be6dfa"),
    ("Win11SDK_10.0.26100_store_libs/5a22e5cde814b041749fb271547f4dd5.cab",
     "$sdk/5a22e5cde814b041749fb271547f4dd5.cab",
     "a145dbce9edf79f6028bf58e67d0f9680be1c080df49a26cea0cc695f8ce8d74"),
    ("Win11SDK_10.0.26100_store_libs/e10768bb6e9d0ea730280336b697da66.cab",
     "$sdk/e10768bb6e9d0ea730280336b697da66.cab",
     "6dd0a318402f912c017f6916c33db4eb82d508b718e30e1ae23987d5db1b6a12"),
    ("Win11SDK_10.0.26100_store_libs/f9b24c8280986c0683fbceca5326d806.cab",
     "$sdk/f9b24c8280986c0683fbceca5326d806.cab",
     "e5254718441412b551fc53efb164dce9e8d0ed9eed356e22d02482d6bb786513"),
    ("Win11SDK_10.0.26100_uap_headers.msi",
     "$sdk/Windows%20SDK%20OnecoreUap%20Headers%20x86-x86_en-us.msi",
     "32592494e62b3dea15a0f1a66084dc2a3b06cb1ad06b9bcb3af2f8b3f69151da"),
    ("Win11SDK_10.0.26100_uap_headers/f2e05dfd38ed343d3de77209cf3ecdae.cab",
     "$sdk/f2e05dfd38ed343d3de77209cf3ecdae.cab",
     "ea067294bf3e4a9ec59520831235a74897210d70ed892f2c5bcf24e2cca6ad8a"),
    ("Win11SDK_10.0.26100_x64_headers.msi",
     "$sdk/Windows%20SDK%20Desktop%20Headers%20x64-x86_en-us.msi",
     "86b2ff056ac52d45cf66bed5989ec4093a495c3ff57de6bbf196ec44d93cbee0"),
    ("Win11SDK_10.0.26100_x64_headers/d1de88680a8e53fe75e01e94dc0ed767.cab",
     "$sdk/d1de88680a8e53fe75e01e94dc0ed767.cab",
     "974ff1a4a295a18de7f1e17f86ee8fbd0ee2873370a71ce560e221814e6121ab"),
    ("Win11SDK_10.0.26100_x64_uap_headers.msi",
     "$sdk/Windows%20SDK%20OnecoreUap%20Headers%20x64-x86_en-us.msi",
     "cb9a16e3f2ebd361a2f9203db795e321ef55f1149842f86e940ccef52c1e5fe2"),
    ("Win11SDK_10.0.26100_x64_uap_headers/b0656253ef2f688d2982eafa2e73f621.cab",
     "$sdk/b0656253ef2f688d2982eafa2e73f621.cab",
     "03f88492c804dbbabf257d905662353522329f988ee9c2e9f1b6d48fcb44db5a"),
    ("ucrt.msi",
     "$vs/fb762014-2a36-4840-8a24-7ff61d1ee019/975874342d151b32b3f4e0eac90db7c8/universal%20crt%20headers%20libraries%20and%20sources-x86_en-us.msi",
     "54448641eef058318b540188245a62982f97ccc462c0c1c1cf3c6d771e26f214"),
    ("ucrt/16ab2ea2187acffa6435e334796c8c89.cab",
     "$vs/8c0441e7-98ee-40ae-9a5a-127bcd5f4c52/a4e7a0a15baf966e92c612347f058e7d/16ab2ea2187acffa6435e334796c8c89.cab",
     "fd8099addd4b177bc38e1c25ead2f1237a3b92979c2b7083eb756c7ff4549f83"),
    ("ucrt/2868a02217691d527e42fe0520627bfa.cab",
     "$vs/8c0441e7-98ee-40ae-9a5a-127bcd5f4c52/0c73cc42594f36fcb900543d5ae1c5d4/2868a02217691d527e42fe0520627bfa.cab",
     "351c9fb52417528084206c13fde01992031e2a79fbbe94e808963ed6470610af"),
    ("ucrt/6ee7bbee8435130a869cf971694fd9e2.cab",
     "$vs/fa0c8bc3-bd08-4c37-a465-4d6b8c951bf6/65b6615dbccc5ab984a6602bccc2fddf/6ee7bbee8435130a869cf971694fd9e2.cab",
     "96d28a324939c9a6bbceb3acfa1061525a0e63ad95ae286a5778ed3e8ae366fa"),
    ("ucrt/78fa3c824c2c48bd4a49ab5969adaaf7.cab",
     "$vs/7d9e4bde-cfb6-4a65-9cf1-8c013670a545/c83ab50003c24faecb1712c036583913/78fa3c824c2c48bd4a49ab5969adaaf7.cab",
     "f4737a26feb8b380788379b2a7710ad306bfb1bf13f5177361f2a0b29dc25737"),
    ("ucrt/7afc7b670accd8e3cc94cfffd516f5cb.cab",
     "$vs/4a925113-4714-47d1-8e22-1d149bb57d9f/f0aa309e7ce05004accdc494ea5be759/7afc7b670accd8e3cc94cfffd516f5cb.cab",
     "495312c864a202eb3301cc63e919f5e83d14c8cde07bf9ebf8054332fa9c7c25"),
    ("ucrt/80dcdb79b8a5960a384abe5a217a7e3a.cab",
     "$vs/7d9e4bde-cfb6-4a65-9cf1-8c013670a545/bb8935c38f52f40c6ff4499e5ce22636/80dcdb79b8a5960a384abe5a217a7e3a.cab",
     "37af50386bf3b5afc2f4117af9988c0bec85e65ae5a9c3a6f0e83eda3a1cd168"),
    ("ucrt/96076045170fe5db6d5dcf14b6f6688e.cab",
     "$vs/8c0441e7-98ee-40ae-9a5a-127bcd5f4c52/c01c850a877e91acdac97a613c6ba339/96076045170fe5db6d5dcf14b6f6688e.cab",
     "a8ec9e2ff216856ad9fdcd6516092c08f33adefbfdc696113f6f31552e7cf138"),
    ("ucrt/a1e2a83aa8a71c48c742eeaff6e71928.cab",
     "$vs/7d9e4bde-cfb6-4a65-9cf1-8c013670a545/c1b2fdd6a1d50f343b8ed11484250233/a1e2a83aa8a71c48c742eeaff6e71928.cab",
     "c777aea86b4126c90b7ae9017a2bf753f57b9dd450761db7d312d5bd8f5874fa"),
    ("ucrt/b2f03f34ff83ec013b9e45c7cd8e8a73.cab",
     "$vs/4a925113-4714-47d1-8e22-1d149bb57d9f/6d97f0ae0c61820e66c6ac988de5f096/b2f03f34ff83ec013b9e45c7cd8e8a73.cab",
     "d0edd2447f7314f283f61b3db56eb65e01ca2b6f24bd4be52aaa285466fbc1ff"),
    ("ucrt/beb5360d2daaa3167dea7ad16c28f996.cab",
     "$vs/4a925113-4714-47d1-8e22-1d149bb57d9f/8ab6a768c40050b35631171e8506e5e2/beb5360d2daaa3167dea7ad16c28f996.cab",
     "3120fb967c9bd33edf5e44370a52708f27c1e249e39bad07f9cb745d094de7fb"),
    ("ucrt/f9ff50431335056fb4fbac05b8268204.cab",
     "$vs/7d9e4bde-cfb6-4a65-9cf1-8c013670a545/e30af4713083de082115ef655cc31621/f9ff50431335056fb4fbac05b8268204.cab",
     "212c2e08ca3aafb8111f780de5b97d5d921b7e0c4346f1455434907c263eb414"),
]

sources = [
    oneapi_jl;
    conda_sources("linux-64", conda_packages)
]

sources_windows = [
    oneapi_jl;
    conda_sources("win-64", conda_packages_windows);
    ArchiveSource("https://github.com/Jake-Shadle/xwin/releases/download/0.10.0/xwin-0.10.0-x86_64-unknown-linux-musl.tar.gz",
                  "d870eb4b2f390878af6da1ccd3cf321d22fcb72720984853b4be732ae597fc88");
    FileSource("$vs/818333a1-5ddd-4c7f-90ab-8c5c9d9fe944/ed3b9b0dbf7910ab676d62db93031fe6709954463e9da2d13c1bd62f36328991/VisualStudio.17.Release.chman",
               "14ccdd4929aa08b2a381f35cb19b2fd65242db2fa2a7dd387c595b817a7ed99b"; filename="vs-channel.json");
    # FileSource can't create directories, so encode the cache path with `--` for `/`
    [FileSource(url, sha256; filename="msvc-" * replace(path, "/" => "--"))
     for (path, url, sha256) in msvc_payloads]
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
    # unpack Microsoft's headers and import libraries, without network access, by
    # putting the payloads where xwin caches its downloads
    for payload in msvc-*; do
        path=${payload#msvc-}
        install -D -m 644 ${payload} xwin-cache/dl/${path//--//}
    done
    # (one thread: xwin's parallel unpacking races on creating the same symlinks)
    RAYON_NUM_THREADS=1 xwin-*/xwin --accept-license --manifest vs-channel.json --cache-dir xwin-cache \
                splat --output ${WORKSPACE}/msvc
    msvc=${WORKSPACE}/msvc
    oneapi=${WORKSPACE}/srcdir/oneapi/Library

    # BinaryBuilder's compiler wrappers target MinGW, so use clang-cl and lld-link
    # from the toolchain directly. The toolchain's llvm-mt is built without libxml2 and
    # can't embed manifests, so link with /MANIFEST:NO (a DLL doesn't need one).
    cat > msvc.cmake <<EOF
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR AMD64)
set(CMAKE_C_COMPILER /opt/${MACHTYPE}/bin/clang-cl)
set(CMAKE_CXX_COMPILER /opt/${MACHTYPE}/bin/clang-cl)
set(CMAKE_LINKER /opt/${MACHTYPE}/bin/lld-link)
set(CMAKE_AR /opt/${MACHTYPE}/bin/llvm-lib)
set(CMAKE_RC_COMPILER /opt/${MACHTYPE}/bin/llvm-rc)
set(CMAKE_MT /opt/${MACHTYPE}/bin/llvm-mt)
set(CMAKE_C_FLAGS_INIT "--target=x86_64-pc-windows-msvc /imsvc${msvc}/crt/include /imsvc${msvc}/sdk/include/ucrt /imsvc${msvc}/sdk/include/um /imsvc${msvc}/sdk/include/shared")
set(CMAKE_CXX_FLAGS_INIT "\${CMAKE_C_FLAGS_INIT} -I${oneapi}/include -I${includedir} -DSYCL_DISABLE_FSYCL_SYCLHPP_WARNING")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "/libpath:${msvc}/crt/lib/x86_64 /libpath:${msvc}/sdk/lib/um/x86_64 /libpath:${msvc}/sdk/lib/ucrt/x86_64 /libpath:${oneapi}/lib /MANIFEST:NO")
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
EOF

    cd oneAPI.jl/deps
    cmake -B build -S . -GNinja \
          -DCMAKE_TOOLCHAIN_FILE=${WORKSPACE}/srcdir/msvc.cmake \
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

builds = [
    (; platforms, sources, products, kwargs=(; preferred_gcc_version=v"8")),
    # the MSVC 14.44 C++ standard library needs Clang 19 or later
    (; platforms=platforms_windows, sources=sources_windows, products=products_windows,
       kwargs=(; preferred_llvm_version=v"19")),
]
filter!(build -> any(should_build_platform.(triplet.(build.platforms))), builds)

# don't let `build_tarballs` select platforms from ARGS, which would build every requested
# platform in each call, and only pass `--register` to the last call
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> !startswith(arg, "--register"), non_platform_ARGS)

for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, script, build.platforms, build.products,
                   dependencies; julia_compat="1.10", build.kwargs...)
end
