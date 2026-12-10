using BinaryBuilder2

name = "Deno"
version = v"2.9.9"

release_url = "https://github.com/denoland/deno/releases/download/v$version"

# Upstream's prebuilt binaries, each unpacked into a directory named after Deno's triplet
sources = [
    ArchiveSource("$release_url/deno-x86_64-unknown-linux-gnu.zip", "96d071a7efe3104f3aab665ea4cfd7be8268a9b0e1ecdb4648b0108da91dd909"; target="x86_64-unknown-linux-gnu"),
    ArchiveSource("$release_url/deno-aarch64-unknown-linux-gnu.zip", "038787cef2029b4c8260abfea17bbfd7b7af2d62e023d4d629d0006848c36df1"; target="aarch64-unknown-linux-gnu"),
    ArchiveSource("$release_url/deno-x86_64-apple-darwin.zip", "a9b39ef1fb1839eb3a5c37573f3967ce43be4ea0cc0592cacec7a924b2f9e6cb"; target="x86_64-apple-darwin"),
    ArchiveSource("$release_url/deno-aarch64-apple-darwin.zip", "09a92f9c78ae8f6215631156dd5585f038aa81f9e20d185d6f8a7dcfe925e17f"; target="aarch64-apple-darwin"),
    ArchiveSource("$release_url/deno-x86_64-pc-windows-msvc.zip", "efdeb5d780faba02b4af2dddaaae6b360c188f97f0e43774df56e0240b7aeade"; target="x86_64-pc-windows-msvc"),
    # Only for the license
    ArchiveSource("$release_url/deno_src.tar.gz", "c48174b9df60e734a2748b8c3b12d2302b26ab83675b2d1a7f1d79ac1b9edf01"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/
install_license deno/LICENSE.md

# Without a C toolchain `${exeext}` is not set
case "${target}" in
    aarch64-apple-darwin*) deno_dir=aarch64-apple-darwin;      deno_exe=deno ;;
    aarch64-linux-gnu*)    deno_dir=aarch64-unknown-linux-gnu; deno_exe=deno ;;
    x86_64-apple-darwin*)  deno_dir=x86_64-apple-darwin;       deno_exe=deno ;;
    x86_64-linux-gnu*)     deno_dir=x86_64-unknown-linux-gnu;  deno_exe=deno ;;
    x86_64-w64-mingw32*)   deno_dir=x86_64-pc-windows-msvc;    deno_exe=deno.exe ;;
    *) echo "Unsupported target ${target}" >&2; exit 1 ;;
esac
install -Dvm 755 "${deno_dir}/${deno_exe}" "${bindir}/${deno_exe}"
"""

platforms = [
    Platform("x86_64", "linux"; libc="glibc"),
    Platform("aarch64", "linux"; libc="glibc"),
    # Upstream's binaries need macOS 12 (Darwin 21)
    Platform("x86_64", "macos"; os_version="21"),
    Platform("aarch64", "macos"; os_version="21"),
    Platform("x86_64", "windows"),
]

products = [
    ExecutableProduct("deno", :deno),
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
        # Upstream's Linux binaries need glibc 2.27, newer than BinaryBuilder2's floor
        check_runtime_requirements = !Sys.islinux(platform),
        # Upstream's macOS binaries link against the system's /usr/lib/libiconv.2.dylib
        extra_system_libraries = Sys.isapple(platform) ? ["libiconv.2.dylib"] : String[],
    ),
    julia_compat = "1.10",
)
