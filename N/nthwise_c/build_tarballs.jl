# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "nthwise_c"
version = v"0.5.0"

# Collection of sources required to complete build.
# Before opening the JuliaPackaging/Yggdrasil PR, replace the placeholder SHA
# below with the 40-character commit SHA from `main` (or the release tag commit)
# once the C99/Julia/R bindings branch is merged and pushed:
#   git rev-parse v0.5.0   # or `git rev-parse origin/main`
sources = [
    GitSource(
        "https://github.com/cvanelteren/nthwise.git",
        "7db653967b22d5421a9089296b13766e2412351e",
    ),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/nthwise

# Rust defaults to static CRT on musl, which breaks cdylib linking.
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

# Give the Windows DLL a `libnthwise_c.dll` internal name to match
# LibraryProduct("libnthwise_c", :libnthwise_c) and emit libnthwise_c.dll.a.
RUSTC_ARGS=()
if [[ "${target}" == *-mingw* ]]; then
    echo "LIBRARY libnthwise_c.dll" > dllname.def
    RUSTC_ARGS+=(-C link-arg=${PWD}/dllname.def)
fi

# Build only the cdylib (skipping the staticlib used by R) against the
# committed workspace Cargo.lock for reproducible offline BinaryBuilder builds.
cargo rustc --release --locked --manifest-path c/Cargo.toml --lib --crate-type cdylib -- "${RUSTC_ARGS[@]}"

install -Dvm 755 target/${rust_target}/release/*nthwise_c.${dlext} "${libdir}/libnthwise_c.${dlext}"
if [[ "${target}" == *-mingw* ]]; then
    install -Dvm 644 target/${rust_target}/release/libnthwise_c.dll.a -t "${prefix}/lib"
fi
install -Dvm 644 c/include/nthwise.h "${includedir}/nthwise.h"
install_license LICENSE
"""

# Start from all supported platforms; pure-Rust edition 2024 crates with rayon
# build across all 18 Yggdrasil platforms (verified in plotato_ffi_jll v0.5.0).
# Exclude individual targets only if they fail in Yggdrasil CI, e.g.:
#   filter!(p -> !(libc(p) == "musl" || arch(p) == "riscv64"), platforms)
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libnthwise_c", :libnthwise_c),
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[]

# Build the tarballs, and possibly a `build.jl` as well.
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
