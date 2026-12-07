using BinaryBuilder

name = "Electron"
version = v"43.9.1"

url_prefix = "https://github.com/electron/electron/releases/download/v$version/electron-v$version"
sources = [
    ArchiveSource("$(url_prefix)-linux-x64.zip", "e533f1e5c5444359f13a01d0f622b03eb3605e8153fe75deec529511841c591b"; unpack_target = "x86_64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-arm64.zip", "13010ef6d4ef6aed570d5188603c368f6e9b5ee591ab6974546faefbab404e2b"; unpack_target = "aarch64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-armv7l.zip", "9625b3d681992c2f23a596d671b54fe51900001da73e0decbd1a786d72d7354a"; unpack_target = "arm-linux-gnueabihf"),

    ArchiveSource("$(url_prefix)-linux-x64.zip", "e533f1e5c5444359f13a01d0f622b03eb3605e8153fe75deec529511841c591b"; unpack_target = "x86_64-linux-musl"),
    ArchiveSource("$(url_prefix)-linux-arm64.zip", "13010ef6d4ef6aed570d5188603c368f6e9b5ee591ab6974546faefbab404e2b"; unpack_target = "aarch64-linux-musl"),
    ArchiveSource("$(url_prefix)-linux-armv7l.zip", "9625b3d681992c2f23a596d671b54fe51900001da73e0decbd1a786d72d7354a"; unpack_target = "arm-linux-musleabihf"),

    # The 7z that extracts `ArchiveSource`s refuses the framework symlinks in the macOS
    # bundles that point through other symlinks, so these are unzipped in the script.
    FileSource("$(url_prefix)-darwin-x64.zip", "87a3db70e9ee9d470b1dff87a8cd4c920e12f20d39ce64b992168d019bce2d7c"; filename = "darwin-x86_64.zip"),
    FileSource("$(url_prefix)-darwin-arm64.zip", "96a870432851e6743226e98fde50679a2ba4a918652a052b53c77663717a2fb0"; filename = "darwin-aarch64.zip"),

    ArchiveSource("$(url_prefix)-win32-x64.zip", "81253a891db450cf0cee7da813605ad69e093f3a27a7b54d6ba9ca771db950dc"; unpack_target = "x86_64-w64-mingw32"),
    ArchiveSource("$(url_prefix)-win32-ia32.zip", "7fd24b8d2ecce75dc4086644e405a9026d362d94902c56e62bc205f4870ab93b"; unpack_target = "i686-w64-mingw32"),
    # ArchiveSource("$(url_prefix)-win32-arm64.zip", "801e520e3ec8a0af1bdab5110846def06af3f427267351eb3c4359a00cd1294e"; unpack_target = "aarch64-w64-mingw32"),  # Not supported by BinaryBuilder
]

script = raw"""
cd ${WORKSPACE}/srcdir
if [[ "${target}" == *-apple-* ]]; then
    unzip -q -d "${target}" "darwin-${target%%-*}.zip"
fi
cd ${target}

# Function to copy license files
copy_licenses() {
    if [[ -f "LICENSE" ]]; then
        install_license LICENSE
    elif [[ -f "LICENSES.chromium.html" ]]; then
        install_license LICENSES.chromium.html
    fi
}

if [[ "${target}" == *-mingw* ]]; then
    # Windows structure - preserve Electron's directory layout
    # Electron expects resources to be in the same directory as the executable
    # All resource files must be co-located with electron.exe:
    # - locales/ directory with .pak files for internationalization
    # - resources/ directory with default_app.asar
    # - icudtl.dat for ICU (International Components for Unicode)
    # - v8_context_snapshot.bin and snapshot_blob.bin for V8 engine
    # - *.pak files for UI resources
    # - vk_swiftshader_icd.json for Vulkan software rendering
    # - All DLL files

    # Install everything to bindir to keep electron.exe with its resources
    mkdir -p "${bindir}"

    # Copy all files to bindir, preserving directory structure
    cp -r * "${bindir}/"

    # Ensure electron.exe is executable
    chmod +x "${bindir}/electron.exe"

    copy_licenses
    if [[ -f "version" ]]; then
        cp "version" "${prefix}/version"
    fi
elif [[ "${target}" == *-apple-* ]]; then
    # macOS structure - Electron.app bundle
    # Note: All resource files (icudtl.dat, v8_context_snapshot.bin, snapshot_blob.bin, *.pak)
    # are already included in the .app bundle at
    # Electron.app/Contents/Frameworks/Electron Framework.framework/Versions/A/Resources/
    if [[ -d "Electron.app" ]]; then
        cp -r Electron.app "${prefix}/Electron.app"
        # Create a wrapper script
        mkdir -p "${bindir}"
        cat > "${bindir}/electron" <<'EOF'
#!/bin/bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "$DIR/Electron.app/Contents/MacOS/Electron" "$@"
EOF
        chmod +x "${bindir}/electron"
    fi

    copy_licenses
else
    # Linux structure - preserve Electron's directory layout
    # Electron expects resources to be in the same directory as the executable
    mkdir -p "${prefix}/lib/electron"

    # Copy all files preserving structure
    cp -r * "${prefix}/lib/electron/"
    chmod +x "${prefix}/lib/electron/electron"

    # Create wrapper script in bin/ that sets up environment
    mkdir -p "${bindir}"
    cat > "${bindir}/electron" <<'EOF'
#!/bin/bash
ELECTRON_DIR="$(cd "$(dirname "$0")/../lib/electron" && pwd)"
export LD_LIBRARY_PATH="${ELECTRON_DIR}:${LD_LIBRARY_PATH}"
exec "${ELECTRON_DIR}/electron" "$@"
EOF
    chmod +x "${bindir}/electron"

    # Also symlink shared libraries to libdir for other packages that might need them
    for so in "${prefix}/lib/electron"/*.so*; do
        if [[ -f "$so" ]]; then
            ln -sf "$so" "${libdir}/$(basename "$so")"
        fi
    done

    copy_licenses
    if [[ -f "version" ]]; then
        cp "version" "${prefix}/version"
    fi
fi
"""

platforms = [
    Platform("x86_64", "linux"; libc="glibc", cxxstring_abi="cxx11"),
    Platform("aarch64", "linux"; libc="glibc", cxxstring_abi="cxx11"),
    Platform("armv7l", "linux"; libc="glibc", cxxstring_abi="cxx11"),

    Platform("x86_64", "linux"; libc="musl", cxxstring_abi="cxx11"),
    Platform("aarch64", "linux"; libc="musl", cxxstring_abi="cxx11"),
    Platform("armv7l", "linux"; libc="musl", cxxstring_abi="cxx11"),

    Platform("x86_64", "macos"),
    Platform("aarch64", "macos"),

    Platform("x86_64", "windows"),
    Platform("i686", "windows"),
    # Platform("aarch64", "windows"),  # Not supported by BinaryBuilder
]

products = Product[
    ExecutableProduct("electron", :electron),
]

# macOS and Windows: Self-contained, only link to OS frameworks/DLLs
# Linux: Requires X11, GTK3, audio, and other GUI libraries
linux_platforms = filter(Sys.islinux, platforms)

dependencies = [
    # X11 dependencies (Linux only)
    Dependency("Xorg_libX11_jll"; platforms=linux_platforms),
    Dependency("Xorg_libXext_jll"; platforms=linux_platforms),
    Dependency("Xorg_libXfixes_jll"; platforms=linux_platforms),
    Dependency("Xorg_libXdamage_jll"; platforms=linux_platforms),
    Dependency("Xorg_libXrandr_jll"; platforms=linux_platforms),
    Dependency("Xorg_libXcomposite_jll"; platforms=linux_platforms),
    Dependency("Xorg_libxcb_jll"; platforms=linux_platforms),

    # GTK and related (Linux only)
    Dependency("GTK3_jll"; platforms=linux_platforms),
    Dependency("Glib_jll"; platforms=linux_platforms),
    Dependency("Pango_jll"; platforms=linux_platforms),
    Dependency("Cairo_jll"; platforms=linux_platforms),
    Dependency("at_spi2_atk_jll"; platforms=linux_platforms),
    Dependency("at_spi2_core_jll"; platforms=linux_platforms),
    Dependency("ATK_jll"; platforms=linux_platforms),

    # Audio (Linux only)
    Dependency("alsa_jll"; platforms=linux_platforms),

    # Other Linux dependencies
    Dependency("Dbus_jll"; platforms=linux_platforms),
    Dependency("Expat_jll"; platforms=linux_platforms),
    Dependency("xkbcommon_jll"; platforms=linux_platforms),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.10")
