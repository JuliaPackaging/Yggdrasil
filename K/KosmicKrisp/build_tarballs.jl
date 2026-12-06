# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "KosmicKrisp"
version = v"26.3.1"

# KosmicKrisp is Mesa's Vulkan driver on top of Metal 4, for Apple silicon Macs running
# macOS 26 or later (https://docs.mesa3d.org/drivers/kosmickrisp.html).
#
# The driver embeds shaders that Mesa compiles from OpenCL C at build time, with its own
# `mesa_clc`, `vtn_bindgen2` and `kk_clc`. Those have to run on the build host, so the
# script first builds them natively against the host's LLVM, SPIRV-LLVM-Translator and
# SPIRV-Tools, then cross-compiles the driver with `-D mesa-clc=system` and
# `-D precomp-compiler=system`, which is how Mesa supports cross builds of such drivers.
# The translator and SPIRV-Headers are sources only for that host step: no JLL ships the
# translator's `LLVMSPIRVLib`, and nothing of either ends up in the JLL.

# Mesa requires LLVMSPIRVLib of the same LLVM major.minor version as LLVM itself, so this
# moves together with the SPIRV-LLVM-Translator tag below.
llvm_version = v"22.1.1"

sources = [
    ArchiveSource("https://archive.mesa3d.org/mesa-$(version).tar.xz",
                  "4e4e438eac7b840a9383988cbb7c08dad8041da544b9319fc26d319fa7348961"),
    GitSource("https://github.com/KhronosGroup/SPIRV-LLVM-Translator.git",
              "f3291db5a751dabec804bfc002746c364acf6646"; tag="v22.1.9"),
    # The commit that SPIRV-LLVM-Translator's spirv-headers-tag.conf names.
    GitSource("https://github.com/KhronosGroup/SPIRV-Headers.git",
              "5c6004e758e0c80185ef2cee93ae5c10fa342a5b"),
    # Mesa needs mako, packaging and PyYAML on a Python >= 3.10, installed with pip below.
    # setuptools is only there to build the MarkupSafe and PyYAML sdists.
    FileSource("https://files.pythonhosted.org/packages/a5/54/12ed58d458474aaab5c3d180173e745a4fe131bb330370596876d19ff60f/mako-1.4.1-py3-none-any.whl",
               "a359d9a94a541213958742b2698d0a7757bb83551767bc468a74b9905aba9617"),
    FileSource("https://files.pythonhosted.org/packages/7e/99/7690b6d4034fffd95959cbe0c02de8deb3098cc577c67bb6a24fe5d7caa7/markupsafe-3.0.3.tar.gz",
               "722695808f4b6457b320fdc131280796bdceb04ab50fe1795cd540799ebe1698"),
    FileSource("https://files.pythonhosted.org/packages/63/34/ba1c580383c9eada3711951fef0795c80b829a078d72188184bcab9dd527/packaging-26.3-py3-none-any.whl",
               "d7193f7c8e4e93f444fde0262bf90af30e16fa0ad0ad44cb553c87339b23cd1c"),
    FileSource("https://files.pythonhosted.org/packages/05/8e/961c0007c59b8dd7729d542c61a4d537767a59645b82a0b521206e1e25c2/pyyaml-6.0.3.tar.gz",
               "d76623373421df22fb4cf8817020cbb7ef15c725b9d5e45f17e189bfc384190f"),
    FileSource("https://files.pythonhosted.org/packages/ef/55/6dc6d6bb953bdfc52519a0059592c52b6e3b8ad51cf8256dffceb55b0610/setuptools-84.2.1-py3-none-any.whl",
               "ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2"),
]

script = raw"""
# The rootfs' Python 3.9 is too old for Mesa, so make a venv of Python_jll's, as Mesa's
# build instructions do, and install the Python packages from `sources` into it.
# Python_jll's pyexpat, which pip and Mesa's XML parsing import, needs Python_jll's
# libexpat rather than the rootfs' older one.
export LD_LIBRARY_PATH=${host_prefix}/lib:${LD_LIBRARY_PATH}
${host_prefix}/bin/python3 -m venv ${WORKSPACE}/venv
source ${WORKSPACE}/venv/bin/activate
pip install --no-index ${WORKSPACE}/srcdir/setuptools-*.whl
pip install --no-index --no-deps --no-build-isolation \
    ${WORKSPACE}/srcdir/mako-*.whl \
    ${WORKSPACE}/srcdir/markupsafe-*.tar.gz \
    ${WORKSPACE}/srcdir/packaging-*.whl \
    ${WORKSPACE}/srcdir/pyyaml-*.tar.gz

# Host tools, installed outside ${prefix} so that none of them ends up in the JLL.
hosttools=${WORKSPACE}/hosttools

cmake -S ${WORKSPACE}/srcdir/SPIRV-LLVM-Translator -B ${WORKSPACE}/build-spirv -GNinja \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_HOST_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=${hosttools} \
    -DLLVM_DIR=${host_prefix}/lib/cmake/llvm \
    -DLLVM_EXTERNAL_SPIRV_HEADERS_SOURCE_DIR=${WORKSPACE}/srcdir/SPIRV-Headers \
    -DLLVM_SPIRV_INCLUDE_TESTS=OFF
ninja -C ${WORKSPACE}/build-spirv -j${nproc} install

cd ${WORKSPACE}/srcdir/mesa-*

cat > ${WORKSPACE}/host.ini <<EOF
[binaries]
llvm-config = '${host_prefix}/tools/llvm-config'
[built-in options]
pkg_config_path = '${hosttools}/lib/pkgconfig:${host_prefix}/lib/pkgconfig'
EOF

# The environment's pkg-config settings are for the target: its sysroot would be prepended
# to the host paths.
env -u PKG_CONFIG_SYSROOT_DIR -u PKG_CONFIG_PATH meson setup build-host \
    --native-file="${MESON_HOST_TOOLCHAIN}" \
    --native-file="${WORKSPACE}/host.ini" \
    --wrap-mode=nodownload \
    -D buildtype=release \
    -D platforms=[] \
    -D vulkan-drivers=kosmickrisp \
    -D gallium-drivers=[] \
    -D opengl=false \
    -D cpp_rtti=false
ninja -C build-host -j${nproc} \
    src/compiler/clc/mesa_clc \
    src/compiler/spirv/vtn_bindgen2 \
    src/kosmickrisp/clc/kk_clc
export PATH=${PWD}/build-host/src/compiler/clc:${PWD}/build-host/src/compiler/spirv:${PWD}/build-host/src/kosmickrisp/clc:${PATH}

# xmlconfig=disabled compiles Mesa's driconf defaults into the library; with it enabled,
# they would be read from drirc files under the build-time prefix, which users don't have.
meson setup build \
    --cross-file="${MESON_TARGET_TOOLCHAIN}" \
    --wrap-mode=nodownload \
    -D buildtype=release \
    -D platforms=macos \
    -D vulkan-drivers=kosmickrisp \
    -D gallium-drivers=[] \
    -D opengl=false \
    -D mesa-clc=system \
    -D precomp-compiler=system \
    -D vulkan-manifest-per-architecture=false \
    -D xmlconfig=disabled
ninja -C build -j${nproc}
ninja -C build install

# The generated manifest has the absolute build-time library path; the Vulkan loader
# resolves a relative `library_path` against the manifest's directory.
python3 - ${prefix}/share/vulkan/icd.d/kosmickrisp_mesa_icd.json <<'PYTHON'
import json, sys
with open(sys.argv[1]) as f:
    icd = json.load(f)
icd["ICD"]["library_path"] = "../../../lib/libvulkan_kosmickrisp.dylib"
with open(sys.argv[1], "w") as f:
    json.dump(icd, f, indent=4)
PYTHON
cat ${prefix}/share/vulkan/icd.d/kosmickrisp_mesa_icd.json

install_license docs/license.rst
"""

# Metal 4 needs the macOS 26 SDK. The deployment target stays at the default, so that the
# Metal 4 classes are weakly linked and the library can load on older macOS.
sources, script = require_macos_sdk("26.0", sources, script; deployment_target="11.0")

# KosmicKrisp is a Metal 4 driver, and Metal 4 runs only on Apple silicon Macs.
platforms = [Platform("aarch64", "macos")]

products = [
    # Not loaded when the JLL is: the driver needs macOS 26, and on older macOS a failure to
    # load it would break every package that depends on the JLL, instead of letting them
    # fall back to another driver such as Lavapipe. Opening the driver is normally the Vulkan
    # loader's job, through `kosmickrisp_icd`.
    LibraryProduct("libvulkan_kosmickrisp", :libvulkan_kosmickrisp; dont_dlopen=true),
    FileProduct("share/vulkan/icd.d/kosmickrisp_mesa_icd.json", :kosmickrisp_icd),
]

dependencies = [
    Dependency("Zlib_jll"; compat="1.2.12"),
    HostBuildDependency(PackageSpec(name="LLVM_full_jll", version=string(llvm_version))),
    HostBuildDependency("SPIRV_Tools_jll"),
    # Only for configuring the native build: Mesa requires libdrm for any Vulkan driver
    # on Linux.
    HostBuildDependency("libdrm_jll"),
    HostBuildDependency("Python_jll"),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10")
