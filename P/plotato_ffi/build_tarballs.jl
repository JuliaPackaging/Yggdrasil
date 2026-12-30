# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "plotato_ffi"
version = v"0.6.0"

# Collection of sources required to complete build
sources = [
    GitSource(
        "https://github.com/cvanelteren/plotato.git",
        "71235990a1da4fdb5aed2a91fd0c9f75b56f321e",
    ),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/plotato

if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

RUSTC_ARGS=()
if [[ "${target}" == *-mingw* ]]; then
    echo "LIBRARY libplotato_ffi.dll" > dllname.def
    RUSTC_ARGS+=(-C link-arg=${PWD}/dllname.def)
fi

cargo rustc --release --locked --manifest-path crates/plotato-ffi/Cargo.toml --lib -- "${RUSTC_ARGS[@]}"

install -Dvm 755 target/${rust_target}/release/*plotato_ffi.${dlext} "${libdir}/libplotato_ffi.${dlext}"
if [[ "${target}" == *-mingw* ]]; then
    install -Dvm 644 target/${rust_target}/release/libplotato_ffi.dll.a -t "${prefix}/lib"
fi
install -Dvm 644 include/plotato.h "${includedir}/plotato.h"
install_license LICENSE
"""

# Start from all supported platforms; exclude only platforms that fail in Yggdrasil CI.
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libplotato_ffi", :libplotato_ffi),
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
