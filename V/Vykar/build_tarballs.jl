using BinaryBuilder, Pkg

name = "Vykar"
version = v"0.24.0"

sources = [
    GitSource("https://github.com/borgbase/vykar.git",
              "cd6782db29bff6638581758af72efcfda1267985";
              tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/vykar

# ring and other cc-rs build scripts compile C helpers for the build host.
export CC_$(echo ${rust_host} | tr '-' '_')=${CC_BUILD}

# Link Zstd_jll rather than bundling zstd-sys's C sources.
# FreeBSD puts .pc files in libdata/pkgconfig.
export ZSTD_SYS_USE_PKG_CONFIG=1
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:+${PKG_CONFIG_PATH}:}${prefix}/libdata/pkgconfig"

if [[ "${target}" == aarch64-* ]]; then
    # aws-lc-sys requires NEON and crypto extensions to assemble its aarch64 crypto routines
    # (runtime-dispatched); scope via AWS_LC_SYS_CFLAGS so other C crates keep baseline CFLAGS.
    export AWS_LC_SYS_CFLAGS="${CFLAGS} -march=armv8-a+crypto"
fi

# Cargo.toml declares rust-version = "1.98" without using 1.98-only features;
# --ignore-rust-version lets it build on BinaryBuilder's 1.97.0 Rust toolchain.
cargo build --release --locked --ignore-rust-version -p vykar-cli -p vykar-server

install -Dvm 755 "target/${rust_target}/release/vykar${exeext}" "${bindir}/vykar${exeext}"
install -Dvm 755 "target/${rust_target}/release/vykar-server${exeext}" "${bindir}/vykar-server${exeext}"
install_license LICENSE
"""

platforms = supported_platforms()
# vykar-storage defines S3_MAX_PART_SIZE (5 GiB) as usize, overflowing 32-bit targets.
filter!(p -> nbits(p) == 64, platforms)
# Rust >= 1.84 links getrandom, which BinaryBuilder's musl 1.1.19 does not provide.
filter!(p -> libc(p) != "musl", platforms)

products = [
    ExecutableProduct("vykar", :vykar),
    ExecutableProduct("vykar-server", :vykar_server),
]

dependencies = [
    # Cargo.lock pins zstd-sys against zstd 1.5.7.
    Dependency("Zstd_jll"; compat="1.5.7"),
    # aws-lc-sys requires nasm on Windows (HostBuildDependency filters against host, not target).
    HostBuildDependency("NASM_jll"),
]

# preferred_gcc_version=v"12.1.0": aws-lc-sys's generated aarch64-linux-gnu assembly uses
# `.arch armv8.2-a+crypto`, which older binutils assemblers reject.
# lock_microarchitecture=false: allows the `-march=armv8-a+crypto` flag on aarch64.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", compilers=[:c, :rust],
               preferred_gcc_version=v"12.1.0", lock_microarchitecture=false)
