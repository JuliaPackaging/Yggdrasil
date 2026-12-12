using BinaryBuilder, Pkg

name = "Vulkan_ValidationLayers"
version = v"1.4.363"

# Upstream builds against the exact dependency commits in scripts/known_good.json, so
# carry those and link them statically. SPIRV-Tools in particular has no stable C++ ABI,
# so linking SPIRV_Tools_jll would make every SPIRV-Tools update break this JLL; the
# layer's version script exports only its own entry points, so the static copy stays
# private. The Vulkan headers come from Vulkan_Headers_jll at the same version.
sources = [
    GitSource("https://github.com/KhronosGroup/Vulkan-ValidationLayers.git",
              "2ea16de84194ced9f7a9fa544f185a1c2717e1b6"; tag="v$(version)"),
    GitSource("https://github.com/KhronosGroup/Vulkan-Utility-Libraries.git",
              "57f01541b3959f2528f769043396e882851a7e75"; tag="v$(version)"),
    GitSource("https://github.com/KhronosGroup/SPIRV-Headers.git",
              "496543121ce6419f23d6fa5d7194ba66c36212d2"; tag="vulkan-sdk-$(version).0"),
    GitSource("https://github.com/KhronosGroup/SPIRV-Tools.git",
              "ef96ed763b43b59b33b31b362f09a02b729fa1c9"; tag="v2026.4"),
]

script = raw"""
# Use CMake_jll instead of the image's older CMake
apk del cmake

cd ${WORKSPACE}/srcdir

# Dependencies are linked statically and must not end up in ${prefix}. The toolchain file
# sets CMAKE_INSTALL_PREFIX itself, so redirect them at install time instead.
deps=${WORKSPACE}/deps
build_dep() {
    local src=$1
    shift
    cmake -S ${src} -B ${src}/build -GNinja \
        -DCMAKE_PREFIX_PATH="${deps};${prefix}" \
        -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        "$@"
    ninja -C ${src}/build -j${nproc}
    cmake --install ${src}/build --prefix ${deps}
}
build_dep SPIRV-Headers -DSPIRV_HEADERS_ENABLE_TESTS=OFF
build_dep SPIRV-Tools \
    -DSPIRV-Headers_SOURCE_DIR=${WORKSPACE}/srcdir/SPIRV-Headers \
    -DSPIRV_WERROR=OFF \
    -DSPIRV_SKIP_TESTS=ON \
    -DSPIRV_SKIP_EXECUTABLES=ON
build_dep Vulkan-Utility-Libraries

cd Vulkan-ValidationLayers
CMAKE_FLAGS=(
    -DCMAKE_INSTALL_PREFIX=${prefix}
    -DCMAKE_PREFIX_PATH="${deps};${prefix}"
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN}
    -DCMAKE_BUILD_TYPE=Release
    -DUPDATE_DEPS=OFF
)
# glibc before 2.18 defines the PRI* macros in C++ only on request
cxxflags="-D__STDC_FORMAT_MACROS"
if [[ "${target}" == *-mingw* ]]; then
    # Code reading BaseDevice::record_guard calls its weak TLS init function, which PE
    # cannot leave undefined, so the link fails. That thread_local is constant-initialized
    # (layers/vulkan/generated/validation_object.cpp), so it needs no init call.
    cxxflags+=" -fno-extern-tls-init"
fi
CMAKE_FLAGS+=(-DCMAKE_CXX_FLAGS="${cxxflags}")
if [[ "${target}" == *-freebsd* ]]; then
    CMAKE_FLAGS+=(-DBUILD_WSI_WAYLAND_SUPPORT=OFF)
fi
cmake -B build -GNinja "${CMAKE_FLAGS[@]}"
ninja -C build -j${nproc} install

# Put the manifest in the same place on every platform, and point it at the library
# relative to itself so the artifact is relocatable; upstream writes a bare file name on
# Unix, which the loader would look up on the system library path.
manifest_dir=${prefix}/share/vulkan/explicit_layer.d
if [[ "${target}" == *-mingw* ]]; then
    mkdir -pv ${manifest_dir}
    mv -v ${bindir}/VkLayer_khronos_validation.json ${manifest_dir}/
    lib_path='..\..\..\bin\VkLayer_khronos_validation.dll'
else
    lib_path=../../../lib/libVkLayer_khronos_validation.${dlext}
fi
python3 - ${manifest_dir}/VkLayer_khronos_validation.json "${lib_path}" <<'PYTHON'
import json, sys
manifest, lib = sys.argv[1], sys.argv[2]
with open(manifest) as f:
    layer = json.load(f)
layer["layer"]["library_path"] = lib
with open(manifest, "w") as f:
    json.dump(layer, f, indent=4)
PYTHON

install_license LICENSE.txt LICENSES/*
for license in Vulkan-Utility-Libraries/LICENSE.md SPIRV-Headers/LICENSE SPIRV-Tools/LICENSE; do
    install -Dvm 644 ${WORKSPACE}/srcdir/${license} ${prefix}/share/licenses/${SRC_NAME}/${license%%/*}-LICENSE
done
"""

platforms = supported_platforms()
# The layer calls pthread_getname_np, which musl has only since 1.2.3; BinaryBuilder builds
# musl targets against an older musl.
filter!(p -> libc(p) != "musl", platforms)
platforms = expand_cxxstring_abis(platforms)

products = [
    LibraryProduct(["libVkLayer_khronos_validation", "VkLayer_khronos_validation"],
                   :libVkLayer_khronos_validation),
    FileProduct("share/vulkan/explicit_layer.d/VkLayer_khronos_validation.json",
                :VkLayer_khronos_validation_json),
]

# The window systems are only needed for their headers: the layer validates the
# corresponding surface calls but does not link the libraries.
x11_platforms = filter(p -> Sys.islinux(p) || Sys.isfreebsd(p), platforms)
dependencies = [
    # The image's CMake 3.21 is older than the 3.22.1 upstream and its dependencies require
    HostBuildDependency(PackageSpec(; name="CMake_jll", version="3.22.2")),
    BuildDependency(PackageSpec(name="Vulkan_Headers_jll", version=string(version))),
    # libstdc++ and libgcc_s; GCC 11 needs GLIBCXX_3.4.29, which 1.0.5 (Julia 1.10) has
    # Julia 1.10 ships 1.0.5. 1.3.0 is the oldest release with artifacts for
    # both libgfortran3 and riscv64.
    Dependency("CompilerSupportLibraries_jll", v"1.3.0"; compat="1.0.5"),
    BuildDependency("Xorg_libX11_jll"; platforms=x11_platforms),
    BuildDependency("Xorg_libxcb_jll"; platforms=x11_platforms),
    BuildDependency("Xorg_libXrandr_jll"; platforms=x11_platforms),
    BuildDependency("Xorg_xorgproto_jll"; platforms=x11_platforms),
    BuildDependency("Wayland_jll"; platforms=filter(Sys.islinux, platforms)),
]

# GCC 10 rejects the union in layers/containers/small_vector.h (implicitly deleted copy
# constructor of BackingStore).
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"11")
