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
    # aws-lc-sys (rustls' aws-lc-rs provider) has hand-written aarch64 crypto assembly
    # that needs the NEON and crypto extensions enabled, as in the iceberg_rust_ffi and
    # rcodesign recipes.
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

# Build the tarballs
# preferred_rust_version: the crate uses edition 2024 (Rust >= 1.85). Pinned to the
# version the iceberg_rust_ffi recipe uses, rather than BinaryBuilder's default.
# preferred_gcc_version=v"12.1.0": aws-lc-sys's aarch64-linux-gnu assembly declares
# `.arch armv8.2-a+crypto`, which older GCC shards' assemblers do not know.
# lock_microarchitecture=false: the compiler wrappers otherwise reject the -march flag
# above. All three as in the iceberg_rust_ffi recipe.
build_tarballs(
    ARGS, name, version, sources, script, platforms, products, dependencies;
    compilers=[:c, :rust], julia_compat="1.9", preferred_gcc_version=v"12.1.0", dont_dlopen=true,
    preferred_rust_version=v"1.97.0", lock_microarchitecture=false,
)
