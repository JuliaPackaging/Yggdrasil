using BinaryBuilder

name = "NodeJS_24"
version = v"24.23.0"

url_prefix = "https://nodejs.org/dist/v$version/node-v$version"
unofficial_url_prefix = "https://unofficial-builds.nodejs.org/download/release/v$version/node-v$version"
# Use Node's release binaries to retain the upstream distribution's toolchains
# and bundled native dependencies until equivalent cross-builds are available.
sources = [
    ArchiveSource("$(url_prefix)-linux-x64.tar.gz", "87245483164e626bcc267117435d5642609c53df37a26cc51d9545cc9956b49a"; unpack_target = "x86_64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-arm64.tar.gz", "bf65da170e4379961830989f2ae8e56cc537797ff836568da955ea66a267a7fd"; unpack_target = "aarch64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-ppc64le.tar.gz", "68b988713e82647db13cfd151554c4750839746a5bba48c52371051e0c358d8b"; unpack_target = "powerpc64le-linux-gnu"),

    ArchiveSource("$(unofficial_url_prefix)-linux-x64-musl.tar.gz", "b666e8f21e391b25e6b88624b3a90aa73aab995a9e045f51c7c06564b12bac18"; unpack_target = "x86_64-linux-musl"),
    ArchiveSource("$(unofficial_url_prefix)-linux-arm64-musl.tar.gz", "e2e982c569bf36632c4ea1588512683479820e85e5bb15918ee1817f269f50e5"; unpack_target = "aarch64-linux-musl"),

    ArchiveSource("$(url_prefix)-darwin-x64.tar.gz", "fea7684ed898b204119a840a8283e7062eb61c5a185c1965996d2ebfc36ef666"; unpack_target = "x86_64-apple-darwin"),
    ArchiveSource("$(url_prefix)-darwin-arm64.tar.gz", "fceeebf57c1f4f18aa6aa92114e60e3a55fa8a31210fffac52a2886b24a957c6"; unpack_target = "aarch64-apple-darwin"),

    ArchiveSource("$(url_prefix)-win-x64.zip", "7f8cb5585b380e593928948c25f94dedea987f5f5a8d51fbbf3b2a1511cc8772"; unpack_target = "x86_64-w64-mingw32"),
]

# Repackage Node's published binaries into the standard JLL layout. The musl
# archives come from the Node.js project's community-maintained builds.
script = raw"""
cd "${WORKSPACE}/srcdir"
# The upstream macOS archives are keyed by architecture, not the SDK version.
archive_target=${target/%-apple-darwin*/-apple-darwin}
cd "${archive_target}"/*

# Keep relative launcher symlinks and the archive's file modes.
find . -mindepth 1 -exec bash -ec '
    for src do
        path=${src#./}
        case "${target}:${path}" in
            *-mingw*:node_modules|*-mingw*:node_modules/*) dest="${bindir}/${path}" ;;
            *) dest="${prefix}/${path}" ;;
        esac
        if [[ -L "${src}" ]]; then
            link=$(readlink "${src}")
            ln -sv -- "${link}" "${dest}"
        else
            mode=$(stat -c %a "${src}")
            if [[ -d "${src}" ]]; then
                install -dvm "${mode}" "${dest}"
            else
                install -Dvm "${mode}" "${src}" "${dest}"
            fi
        fi
    done
' bash {} +

if [[ "${target}" == *-mingw* ]]; then
    for file in node.exe npm npm.cmd npx npx.cmd; do
        install -Dvm 0755 "${file}" "${bindir}/${file}"
    done
fi
install_license LICENSE
"""

platforms = supported_platforms()
# This recipe can only repackage platforms for which it has an archive.
filter!(p -> any(s -> s.unpack_target == triplet(p), sources), platforms)
platforms = expand_cxxstring_abis(platforms; skip = !Sys.islinux)

products = [
    ExecutableProduct("node", :node),
    FileProduct("bin/npm", :npm),
    FileProduct("bin/npx", :npx),
]

# Linux release binaries use the system GCC runtime. On minimal Alpine,
# install libstdc++, which also pulls in libgcc for libgcc_s.so.1.
dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat = "1.6")
