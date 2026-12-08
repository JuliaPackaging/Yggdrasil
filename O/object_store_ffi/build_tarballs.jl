using BinaryBuilder

name = "object_store_ffi"
version = v"0.12.9"

sources = [
    # https://github.com/RelationalAI/object_store_ffi/commit/ecb15d1d97bc638728a781257c46b73e366d6b2c
    GitSource("https://github.com/RelationalAI/object_store_ffi.git", "ecb15d1d97bc638728a781257c46b73e366d6b2c")
]

# Bash recipe for building across all platforms
script = raw"""
if [[ "${target}" == aarch64-* ]]; then
    # aws-lc-sys (pulled in via rustls/hyper-rustls) requires the NEON and
    # crypto extensions to be statically enabled on aarch64 (every real
    # aarch64 CPU has them, but neither clang's bare arm64-apple-macosx
    # target nor the aarch64-linux-gnu assembler enable them by default,
    # so aws-lc-sys's hand-written crypto assembly fails to assemble:
    # "selected processor does not support `aese ...'" etc). Same fix as
    # the rcodesign recipe (for Apple) and needed for aarch64-linux-gnu too.
    export CFLAGS="${CFLAGS} -march=armv8-a+crypto"
fi

cd ${WORKSPACE}/srcdir/object_store_ffi/
cargo rustc --release --lib --crate-type=cdylib
install -Dvm 755 "target/${rust_target}/release/libobject_store_ffi.${dlext}" "${libdir}/libobject_store_ffi.${dlext}"
"""

# We could potentially support more platforms, if required.
# Except perhaps i686 Windows and Musl systems.
platforms = [
    Platform("aarch64", "macos"),
    Platform("x86_64",  "linux"),
    Platform("x86_64",  "macos"),
    Platform("aarch64", "linux"),
]

# The products that we will ensure are always built
products = [
    LibraryProduct("libobject_store_ffi", :libobject_store_ffi),
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
    Dependency("OpenSSL_jll"; compat="3.0.14")
]

# object_store_ffi's MSRV is 1.95; pin explicitly rather than relying on
# BinaryBuilder's default (the single newest Rust version known across all
# toolchain shards), which isn't necessarily published for every platform yet.
#
# preferred_gcc_version=v"12.1.0": aws-lc-sys's generated aarch64-linux-gnu
# assembly (aesv8-gcm-armv8-unroll8.S) declares `.arch armv8.2-a+crypto`,
# which the assembler bundled with BinaryBuilder's default/older GCC
# shards (e.g. GCC 5) doesn't recognize ("unknown architecture"). Matches
# rcodesign's recipe, which hits the same aws-lc/aws-lc-sys requirement on
# aarch64-linux-gnu and already pins the same GCC version for this reason.
#
# lock_microarchitecture=false: the compiler wrappers otherwise reject the
# -march flag aarch64-apple-darwin needs above (see rcodesign's recipe,
# which hits the same aws-lc-sys requirement).
build_tarballs(
    ARGS, name, version, sources, script, platforms, products, dependencies;
    compilers=[:c, :rust], julia_compat="1.9", preferred_gcc_version=v"12.1.0", dont_dlopen=true,
    preferred_rust_version=v"1.97.0", lock_microarchitecture=false,
)
