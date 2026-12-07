# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

# Headless VST3 host and native live-session engine from AudioPlugins.jl
# (https://github.com/SciML/AudioPlugins.jl), exposing scalar-double singleton
# and instance hosting plus the `ap_live_*` ABI against static libraries from vst3sdk_jll.
name = "VST3Host"
version = v"1.9.0"

sources = [
    GitSource("https://github.com/SciML/AudioPlugins.jl.git",
              "24384e84d4a700d24e79a5410792e45714a0d25f"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/AudioPlugins.jl
install_license LICENSE csrc/vendor/CLAP-LICENSE csrc/vendor/miniaudio.LICENSE

SDK=${includedir}/vst3sdk
SDKLIB=${prefix}/lib/vst3sdk
LIVE_LIBS="-pthread -lm"
if [[ "${target}" == *-mingw* ]]; then
    LIVE_LIBS="${LIVE_LIBS} -lole32 -luuid -luser32 -lwinmm"
elif [[ "${target}" == *-apple-* ]]; then
    # __builtin_available needs ___isPlatformVersionAtLeast from compiler-rt
    LIVE_LIBS="${LIVE_LIBS} -framework CoreFoundation -framework CoreAudio -framework AudioToolbox -L${libdir}/darwin -lclang_rt.osx"
else
    LIVE_LIBS="${LIVE_LIBS} -ldl"
fi

mkdir -pv "${libdir}" "${includedir}"

HOSTING=${SDK}/public.sdk/source/vst/hosting
if [[ "${target}" == *-mingw* ]]; then
    MODULE=${HOSTING}/module_win32.cpp
    EXTRA_LIBS="-lole32 -lshlwapi -lshell32 -luuid"   # module_win32.cpp: COM, PathRemoveFileSpec, SHGetKnownFolderPath + FOLDERID_* GUIDs
elif [[ "${target}" == *-apple-* ]]; then
    MODULE=${HOSTING}/module_mac.mm
    EXTRA_FLAGS="-fobjc-arc"     # module_mac.mm insists on ARC
    EXTRA_LIBS="-framework CoreFoundation -framework Foundation"
else
    MODULE=${HOSTING}/module_linux.cpp
    EXTRA_LIBS="-ldl -lpthread"
fi

# Upstream csrc/CMakeLists.txt builds only the combined audioplugins_live test
# library, so compile libvst3_host directly with CC/CXX.
${CC} -std=gnu11 -O2 -fPIC -fvisibility=hidden -DAP_LIVE_WITH_DEVICE \
    -c csrc/clap_live.c -o clap_live.o
${CC} -std=gnu11 -O2 -fPIC -fvisibility=hidden -DAP_LIVE_WITH_DEVICE \
    -c csrc/live_device.c -o live_device.o
${CXX} -std=c++17 -O2 -fPIC -shared -fvisibility=hidden -fvisibility-inlines-hidden \
    ${EXTRA_FLAGS:-} -DRELEASE=1 -I"${SDK}" \
    -o "${libdir}/libvst3_host.${dlext}" \
    csrc/vst3_host.cpp csrc/vst3_live.cpp clap_live.o live_device.o ${HOSTING}/plugprovider.cpp ${MODULE} \
    -L"${SDKLIB}" -lsdk_hosting -lsdk_common -lsdk -lbase -lpluginterfaces ${EXTRA_LIBS} ${LIVE_LIBS}
install -Dvm 644 csrc/vst3_host.h "${includedir}/vst3_host.h"
install -Dvm 644 csrc/clap_live.h "${includedir}/clap_live.h"
install -Dvm 644 csrc/live_device.h "${includedir}/live_device.h"
"""

# Same SDK and deployment target as vst3sdk: the hosting sources use
# std::filesystem, and -fobjc-arc below 10.11 would need libarclite, which
# current SDKs no longer ship.
sources, script = require_macos_sdk("11.3", sources, script; deployment_target="10.15")

platforms = supported_platforms()
# vst3sdk_jll does not support FreeBSD (VST3 SDK has no module_freebsd implementation).
filter!(!Sys.isfreebsd, platforms)
platforms = expand_cxxstring_abis(platforms)

products = [
    LibraryProduct("libvst3_host", :libvst3_host),
]

dependencies = [
    BuildDependency("vst3sdk_jll"),
    # The host links libstdc++ and libgcc_s; 1.0.5 is what Julia 1.10.0 ships.
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5"),
    BuildDependency("LLVMCompilerRT_jll"; platforms = filter(Sys.isapple, platforms)),
]

# C++17 with std::filesystem in vst3_host.cpp and vst3sdk_jll: GCC 9 or newer.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"9")
