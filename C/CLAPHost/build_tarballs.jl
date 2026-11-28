# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

# Headless CLAP host and native live-session engine from AudioPlugins.jl
# (https://github.com/SciML/AudioPlugins.jl), exposing scalar-double singleton
# and instance hosting plus the `ap_live_*` ABI against vendored MIT CLAP headers.
name = "CLAPHost"
version = v"1.8.2"

sources = [
    GitSource("https://github.com/SciML/AudioPlugins.jl.git",
              "bea381ef2584fc6e31d04cf16b63e18ff1d769df"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/AudioPlugins.jl
install_license LICENSE csrc/vendor/CLAP-LICENSE csrc/vendor/miniaudio.LICENSE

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
# Upstream csrc/CMakeLists.txt builds only the combined audioplugins_live test
# library, so compile libclap_host directly with CC.
${CC} -std=gnu11 -O2 -fPIC -shared -Wall -Wextra -DAP_LIVE_WITH_DEVICE \
    -o "${libdir}/libclap_host.${dlext}" \
    csrc/clap_host.c csrc/clap_live.c csrc/live_device.c ${LIVE_LIBS}
install -Dvm 644 csrc/clap_host.h "${includedir}/clap_host.h"
install -Dvm 644 csrc/clap_live.h "${includedir}/clap_live.h"
install -Dvm 644 csrc/live_device.h "${includedir}/live_device.h"
"""

# csrc/live_device.c uses <os/workgroup.h> / kAudioDevicePropertyIOThreadOSWorkgroup
# (guarded at runtime by __builtin_available(macOS 11.0, *)).
sources, script = require_macos_sdk("11.3", sources, script; deployment_target="10.15")

platforms = supported_platforms()

products = [
    LibraryProduct("libclap_host", :libclap_host),
]

dependencies = [
    BuildDependency("LLVMCompilerRT_jll"; platforms = filter(Sys.isapple, platforms)),
]

# csrc/live_device.c and csrc/clap_live.c use C11 <stdatomic.h> (GCC >= 4.9).
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"5")
