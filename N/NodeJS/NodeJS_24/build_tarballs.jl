using BinaryBuilder

name = "NodeJS_24"
version = v"24.22.1"

url_prefix = "https://nodejs.org/dist/v$version/node-v$version"
unofficial_url_prefix = "https://unofficial-builds.nodejs.org/download/release/v$version/node-v$version"
sources = [
    ArchiveSource("$(url_prefix)-linux-x64.tar.gz", "eb6728e77c576a35162c122c45ccadf224d89ff00abc8dae46cc2897c6002d7c"; unpack_target = "x86_64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-arm64.tar.gz", "33c37be234ba8bee041961047b19160f4d7d0f164e8e246f78bdd10feff148b3"; unpack_target = "aarch64-linux-gnu"),
    ArchiveSource("$(url_prefix)-linux-ppc64le.tar.gz", "9ce5728445016b29e49ad098f7a336061aa5f770d177d927278bc26fd626e643"; unpack_target = "powerpc64le-linux-gnu"),

    ArchiveSource("$(unofficial_url_prefix)-linux-x64-musl.tar.gz", "0a9eddce2d2e8f3addbe94fa46d751325b2d74f7fd1ce63296164d36b6dfc6e5"; unpack_target = "x86_64-linux-musl"),
    ArchiveSource("$(unofficial_url_prefix)-linux-arm64-musl.tar.gz", "8254125825a3e5e834bd8a260dab4c8303f720464a741506ec27989b9ba1769b"; unpack_target = "aarch64-linux-musl"),

    ArchiveSource("$(url_prefix)-darwin-x64.tar.gz", "d132557e7ee2b85af08b0c8c34338e65c6430f2238d01f727728ef42dc83b035"; unpack_target = "x86_64-apple-darwin"),
    ArchiveSource("$(url_prefix)-darwin-arm64.tar.gz", "89c682593d76cd44233fa53b1563264e7de9cbb189cad169135c5b4fadfbc0a7"; unpack_target = "aarch64-apple-darwin"),

    ArchiveSource("$(url_prefix)-win-x64.zip", "d2046d28c2c3dcd211ac5145c0bf30e2047ef9dfb306693c8c6e2eccd8b95fa5"; unpack_target = "x86_64-w64-mingw32"),
]

# Repackage Node's published binaries into the standard JLL layout. The musl
# archives come from the Node.js project's community-maintained builds.
script = raw"""
cd ${WORKSPACE}/srcdir/
# The upstream macOS archives are keyed by architecture, not the SDK version.
archive_target=${target/%-apple-darwin*/-apple-darwin}
cp -vr "${archive_target}"/*/* "${prefix}/."
cd ${prefix}
if [[ "${target}" == *-mingw* ]]; then
    for file in node.exe npm npm.cmd npx npx.cmd; do
        install -Dvm 0755 "${file}" "${bindir}/${file}"
    done
    mv -v node_modules "${bindir}/."
fi
install_license LICENSE
"""

platforms = [
    Platform("x86_64", "linux"; libc="glibc", cxxstring_abi="cxx11"),
    Platform("aarch64", "linux"; libc="glibc", cxxstring_abi="cxx11"),
    Platform("powerpc64le", "linux"; libc="glibc", cxxstring_abi="cxx11"),

    Platform("x86_64", "linux"; libc="musl", cxxstring_abi="cxx11"),
    Platform("aarch64", "linux"; libc="musl", cxxstring_abi="cxx11"),

    Platform("x86_64", "macos"),
    Platform("aarch64", "macos"),

    Platform("x86_64", "windows"),
]

products = [
    ExecutableProduct("node", :node),
    FileProduct("bin/npm", :npm),
    FileProduct("bin/npx", :npx),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat = "1.6")
