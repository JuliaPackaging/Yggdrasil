using BinaryBuilder

name = "Datamonger"
version = v"0.9.0"

sources = [GitSource(
    "https://github.com/jolars/datamonger.git",
    "d9b3bd8e15efc3959522666169b1201002cade44";
    tag = "datamonger-ffi-v$(version)",
)]

script = raw"""
cd ${WORKSPACE}/srcdir/datamonger/crates/datamonger-ffi

# Rust defaults to a static C runtime on musl, which prevents cdylib builds.
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="${RUSTFLAGS} -C target-feature=-crt-static"
fi

# The cc crate adds -march on 32-bit Linux, where BinaryBuilder selects the CPU baseline.
if [[ "${target}" == *-linux-* && "${nbits}" == 32 ]]; then
    export CRATE_CC_NO_DEFAULTS=1
    export TARGET_CFLAGS="${TARGET_CFLAGS} -O3 -ffunction-sections -fdata-sections -fPIC"
fi

cargo build --release --locked --target=${rust_target} --target-dir target
install -Dvm755 target/${rust_target}/release/*datamonger_ffi.${dlext} ${libdir}/datamonger_ffi.${dlext}
install -Dvm644 include/datamonger.h ${includedir}/datamonger.h
install_license ../../LICENSE
# Cargo statically links the bundled XZ and Zstandard libraries.
install_license "${CARGO_HOME}"/registry/src/*/liblzma-sys-*/xz/COPYING.0BSD
install -Dvm 644 "${CARGO_HOME}"/registry/src/*/zstd-sys-*/zstd/LICENSE "${prefix}/share/licenses/${SRC_NAME}/LICENSE.zstd"
"""

platforms = supported_platforms()
# CompilerSupportLibraries_jll 1.0.5 has no RISC-V artifacts.
filter!(p -> arch(p) != "riscv64", platforms)
# CompilerSupportLibraries_jll 1.0.5 has no aarch64 FreeBSD artifact.
filter!(p -> !(Sys.isfreebsd(p) && arch(p) == "aarch64"), platforms)

products = [
    LibraryProduct("datamonger_ffi", :libdatamonger_ffi),
]

# The Rust library links to libgcc_s for unwinding on glibc Linux.
dependencies = [Dependency("CompilerSupportLibraries_jll"; compat = "1.0.5")]

build_tarballs(
    ARGS,
    name,
    version,
    sources,
    script,
    platforms,
    products,
    dependencies;
    compilers = [:c, :rust],
    julia_compat = "1.10",
)
