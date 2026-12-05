using BinaryBuilder

name = "Electron"
version = v"43.4.1"

url_prefix = "https://github.com/electron/electron/releases/download/v$version/electron-v$version"
sources = [
    ArchiveSource("$(url_prefix)-linux-x64.zip", "79d4efd69f0ccf1fc11891ea5075329c7b3faddad79a08d9fb395bbd63169acf"; unpack_target = "x86_64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-arm64.zip", "9e2b5cfbd387e138f06c7bb19b399bb3ee487dbb4110215df097d94e80431892"; unpack_target = "aarch64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-armv7l.zip", "2875860d6b7cb2e8a0142fb87f9f7be50a382a87a24bf15a0861f20ba53dc400"; unpack_target = "arm-linux-gnueabihf"),

    ArchiveSource("$(url_prefix)-linux-x64.zip", "79d4efd69f0ccf1fc11891ea5075329c7b3faddad79a08d9fb395bbd63169acf"; unpack_target = "x86_64-linux-musl"),
    ArchiveSource("$(url_prefix)-linux-arm64.zip", "9e2b5cfbd387e138f06c7bb19b399bb3ee487dbb4110215df097d94e80431892"; unpack_target = "aarch64-linux-musl"),
    ArchiveSource("$(url_prefix)-linux-armv7l.zip", "2875860d6b7cb2e8a0142fb87f9f7be50a382a87a24bf15a0861f20ba53dc400"; unpack_target = "arm-linux-musleabihf"),

    # The 7z that extracts `ArchiveSource`s refuses the framework symlinks in the macOS
    # bundles that point through other symlinks, so these are unzipped in the script.
    FileSource("$(url_prefix)-darwin-x64.zip", "4fd0f1826660a94216a0633600a3c3e2cd87ee9e4bc6f0e1edf717ad8e30c10b"; filename = "darwin-x86_64.zip"),
    FileSource("$(url_prefix)-darwin-arm64.zip", "fe3cac8cbfd9ba1739fac6c69166cf30848741f93cbe251d800ae6ef7cebb64b"; filename = "darwin-aarch64.zip"),

    ArchiveSource("$(url_prefix)-win32-x64.zip", "c2ef9a5f65472c34d14bd3e67b7d14e66b0c01f124aba45263d6a4232160e13a"; unpack_target = "x86_64-w64-mingw32"),
    ArchiveSource("$(url_prefix)-win32-ia32.zip", "22cc6a2ff1dc7dd1693227e9ca9845c8ec6700a6c93309575810fa839bc822c0"; unpack_target = "i686-w64-mingw32"),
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
