using BinaryBuilder2

# Collection of pre-built pandoc binaries
name = "pandoc"
pandoc_ver = "3.15"
version = VersionNumber(pandoc_ver)

url_prefix = "https://github.com/jgm/pandoc/releases/download/$(pandoc_ver)/pandoc-$(pandoc_ver)"

# Upstream's prebuilt binaries, each unpacked into a directory named after upstream's platform name.
# pandoc is written in Haskell, and BinaryBuilder has no GHC toolchain to build it from source.
sources = [
    ArchiveSource("$(url_prefix)-linux-amd64.tar.gz", "b1b952cf00581713d9141f571b1855bc40fc766061ea97e51bba6f48efa0ddac"; target="linux-amd64"),
    ArchiveSource("$(url_prefix)-linux-arm64.tar.gz", "715e5137b7594c243c4f5462ebae6d62d9d3f5bfa826f4ae833ade5e40a07052"; target="linux-arm64"),
    ArchiveSource("$(url_prefix)-x86_64-macOS.zip", "90e0c66d00fb4dd2333c11d26498f57093548a68e58a1d0f5ffe874dd8624ca8"; target="x86_64-macOS"),
    ArchiveSource("$(url_prefix)-arm64-macOS.zip", "71b87dae3a842e217588afcc2a263562eed7e97c262b15793721d7a687f17903"; target="arm64-macOS"),
    ArchiveSource("$(url_prefix)-windows-x86_64.zip", "e2a4ef90759932b574f4e4afcf624b7f8b9b14cbba8744e86266a9096d351247"; target="windows-x86_64"),
    FileSource("https://raw.githubusercontent.com/jgm/pandoc/$(pandoc_ver)/COPYRIGHT", "842e33ef01625e93f85bebb8bac83aa570186b7aa77a09971257cc29f8f60740"),
    FileSource("https://raw.githubusercontent.com/jgm/pandoc/$(pandoc_ver)/COPYING.md", "3ebfbf9235b049d384cdba5a66a1a3434bb544391e720b76faa8e1b3ee61a4e5"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/
install_license COPYRIGHT
install_license COPYING.md

# Without a C toolchain `${exeext}` is not set
case "${target}" in
    aarch64-apple-darwin*) pandoc_exe=arm64-macOS/pandoc-*/bin/pandoc ;;
    aarch64-linux-gnu*)    pandoc_exe=linux-arm64/pandoc-*/bin/pandoc ;;
    x86_64-apple-darwin*)  pandoc_exe=x86_64-macOS/pandoc-*/bin/pandoc ;;
    x86_64-linux-gnu*)     pandoc_exe=linux-amd64/pandoc-*/bin/pandoc ;;
    x86_64-w64-mingw32*)   pandoc_exe=windows-x86_64/pandoc-*/pandoc.exe ;;
    *) echo "Unsupported target ${target}" >&2; exit 1 ;;
esac
install -Dvm 755 ${pandoc_exe} "${bindir}/$(basename ${pandoc_exe})"
"""

platforms = [
    Platform("x86_64", "linux"; libc="glibc"),
    Platform("aarch64", "linux"; libc="glibc"),
    Platform("x86_64", "macos"),
    Platform("aarch64", "macos"),
    Platform("x86_64", "windows"),
]

products = [
    ExecutableProduct("pandoc", :pandoc),
]

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    # Nothing is compiled, we only repackage upstream's binaries
    host_toolchains = [HostToolsToolchain()],
    target_toolchains = [],
    audit_config = platform -> AuditConfig(;
        # Upstream's macOS binaries need macOS 15.0, newer than BinaryBuilder2's macOS 11.1
        # SDK allows. The Linux binaries are static.
        check_runtime_requirements = !Sys.isapple(platform),
        # Upstream's macOS binaries link against these libraries from the system's /usr/lib
        extra_system_libraries = Sys.isapple(platform) ? ["libiconv.2.dylib", "libcharset.1.dylib", "libffi.dylib"] : String[],
    ),
    julia_compat = "1.6",
)
