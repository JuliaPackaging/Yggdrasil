"""
Cross-compile x86-64 Windows libraries with the MSVC ABI using Clang and Ninja.
Use this when linking against C++ libraries built with MSVC. The resulting C++
ABI is incompatible with MinGW.

    include(joinpath(YGGDRASIL_DIR, "platforms", "msvc.jl"))
    sources = vcat(sources, MSVC.sources())
    script = MSVC.setup * script

Use a Windows-only source list and script, pass `preferred_llvm_version=MSVC.llvm_version`
to `build_tarballs`, and configure CMake with `-GNinja -DCMAKE_TOOLCHAIN_FILE=\${CMAKE_TARGET_TOOLCHAIN}`.
Declare MSVCRuntime_jll as a runtime dependency if needed.

Setup accepts Microsoft's terms via xwin. Check the VS 2022 Build Tools and
Windows SDK licenses before use. Keep the build inputs private to licensed
builders and out of the artifact.
https://visualstudio.microsoft.com/license-terms/vs2022-ga-diagnosticbuildtools/
"""
module MSVC

using BinaryBuilder: ArchiveSource, FileSource

# The MSVC 14.44 standard library requires Clang 19 or later.
const llvm_version = v"19"

# xwin 0.10.0 selects these payloads from the Visual Studio 17.14 channel
# (https://aka.ms/vs/17/release/channel) for MSVC 14.44 and Windows SDK 10.0.26100.
# To update, run `xwin --accept-license --manifest <channel> download` and match
# the cache paths below to URLs and hashes in the channel's VisualStudio.vsman.
const vs = "https://download.visualstudio.microsoft.com/download/pr"
const sdk = "$vs/8d9439fc-b60d-44e9-88b6-bae33b111f88/Win11Sdk/Sept2026Servicing26100/WindowsSDK261009457/Installers"
const payloads = [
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

sources() = [
    ArchiveSource("https://github.com/Jake-Shadle/xwin/releases/download/0.10.0/xwin-0.10.0-x86_64-unknown-linux-musl.tar.gz",
                  "d870eb4b2f390878af6da1ccd3cf321d22fcb72720984853b4be732ae597fc88");
    FileSource("$vs/818333a1-5ddd-4c7f-90ab-8c5c9d9fe944/ed3b9b0dbf7910ab676d62db93031fe6709954463e9da2d13c1bd62f36328991/VisualStudio.17.Release.chman",
               "14ccdd4929aa08b2a381f35cb19b2fd65242db2fa2a7dd387c595b817a7ed99b"; filename="vs-channel.json");
    # FileSource can't create directories, so encode the cache path with `--` for `/`
    [FileSource(url, sha256; filename="msvc-" * replace(path, "/" => "--"))
     for (path, url, sha256) in payloads]
]

const setup = raw"""
if [[ "${target}" != x86_64-w64-mingw32 ]]; then
    echo "The MSVC toolchain only supports x86_64-w64-mingw32" >&2
    exit 1
fi

cd ${WORKSPACE}/srcdir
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

# Bypass the MinGW compiler wrappers. llvm-mt lacks libxml2, so disable
# manifest embedding for DLLs.
CMAKE_TARGET_TOOLCHAIN=${WORKSPACE}/msvc.cmake
cat > ${CMAKE_TARGET_TOOLCHAIN} <<EOF
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR AMD64)
set(CMAKE_C_COMPILER_TARGET x86_64-pc-windows-msvc)
set(CMAKE_CXX_COMPILER_TARGET x86_64-pc-windows-msvc)
set(CMAKE_C_COMPILER /opt/${MACHTYPE}/bin/clang-cl)
set(CMAKE_CXX_COMPILER /opt/${MACHTYPE}/bin/clang-cl)
set(CMAKE_LINKER /opt/${MACHTYPE}/bin/lld-link)
set(CMAKE_AR /opt/${MACHTYPE}/bin/llvm-lib)
set(CMAKE_RC_COMPILER /opt/${MACHTYPE}/bin/llvm-rc)
set(CMAKE_MT /opt/${MACHTYPE}/bin/llvm-mt)
set(CMAKE_C_FLAGS_INIT "/imsvc${msvc}/crt/include /imsvc${msvc}/sdk/include/ucrt /imsvc${msvc}/sdk/include/um /imsvc${msvc}/sdk/include/shared")
set(CMAKE_CXX_FLAGS_INIT "\${CMAKE_C_FLAGS_INIT}")
set(CMAKE_EXE_LINKER_FLAGS_INIT "/libpath:${msvc}/crt/lib/x86_64 /libpath:${msvc}/sdk/lib/um/x86_64 /libpath:${msvc}/sdk/lib/ucrt/x86_64")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "\${CMAKE_EXE_LINKER_FLAGS_INIT} /MANIFEST:NO")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "\${CMAKE_SHARED_LINKER_FLAGS_INIT}")
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
EOF
"""

end
