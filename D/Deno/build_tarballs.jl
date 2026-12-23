using BinaryBuilder2

name = "Deno"
version = v"2.9.10"

release_url = "https://github.com/denoland/deno/releases/download/v$version"

# Upstream's prebuilt binaries, each unpacked into a directory named after Deno's triplet
sources = [
    ArchiveSource("$release_url/deno-x86_64-unknown-linux-gnu.zip", "8ce63c0f2940d01c56d01c24669876398f2308ace98791f0648e882e09cb2b63"; target="x86_64-unknown-linux-gnu"),
    ArchiveSource("$release_url/deno-aarch64-unknown-linux-gnu.zip", "1bd35139f9c0834e9b79d251584109cbe645954262f6378de313dae527d98e2c"; target="aarch64-unknown-linux-gnu"),
    ArchiveSource("$release_url/deno-x86_64-apple-darwin.zip", "23cf3f22b41bed39eb3b417f75420125241a6813f82d2e13c582b3d7da54f26c"; target="x86_64-apple-darwin"),
    ArchiveSource("$release_url/deno-aarch64-apple-darwin.zip", "ca251cc3a3e5372d6e3e45fe897f618b85b810996d23397d5c07c2581e7d0b85"; target="aarch64-apple-darwin"),
    ArchiveSource("$release_url/deno-x86_64-pc-windows-msvc.zip", "a450f28de01bcad49005eb4a1963883e871c19a0a1f642292882e5d079f3482d"; target="x86_64-pc-windows-msvc"),
    # Only for the license
    ArchiveSource("$release_url/deno_src.tar.gz", "f8ab66f54dd4f559e97223da758146e2a6223adc69cefa340f2345db7d345110"),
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
    Platform("x86_64", "macos"),
    Platform("aarch64", "macos"),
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
        # Upstream's binaries need glibc 2.27 on Linux and macOS 12 on macOS, newer than
        # BinaryBuilder2's glibc floor and its macOS 11.1 SDK allow
        check_runtime_requirements = Sys.iswindows(platform),
        # Upstream's macOS binaries link against the system's /usr/lib/libiconv.2.dylib
        extra_system_libraries = Sys.isapple(platform) ? ["libiconv.2.dylib"] : String[],
    ),
    julia_compat = "1.10",
)
