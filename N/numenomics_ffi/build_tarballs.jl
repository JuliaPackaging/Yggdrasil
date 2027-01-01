# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "numenomics_ffi"
version = v"0.10.0"

sources = [
    GitSource(
        "https://github.com/Numenomics/numenomics.git",
        "84a2f833a6b73b6f2cff53282ca3377a635b1a3c";
        tag="v$(version)",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/numenomics

if [[ "${target}" == *-musl* ]]; then
    # Rust's musl targets default to static CRT, which prevents building a cdylib.
    export RUSTFLAGS="${RUSTFLAGS} -C target-feature=-crt-static"
fi

RUSTC_ARGS=()
if [[ "${target}" == *-apple-* ]]; then
    # rustc passes -liconv on macOS even when no iconv symbols are referenced;
    # strip unused dylibs so the library does not link /usr/lib/libiconv.2.dylib.
    RUSTC_ARGS+=(-C link-arg=-Wl,-dead_strip_dylibs)
fi
if [[ "${target}" == *-mingw* ]]; then
    # Record the lib-prefixed DLL name in the DLL and its import library so it
    # matches the installed filename.
    echo "LIBRARY libnumenomics_ffi.dll" > dllname.def
    RUSTC_ARGS+=(-C link-arg=${PWD}/dllname.def)
fi

# The workspace declares rust-version = "1.101", while numenomics-ffi compiles
# cleanly with BinaryBuilder's Rust toolchain; remove --ignore-rust-version
# once BinaryBuilder ships Rust >= 1.101.
cargo rustc --release --locked --ignore-rust-version -p numenomics-ffi --lib -- "${RUSTC_ARGS[@]}"

install -Dvm 755 "target/${rust_target}/release/"*numenomics_ffi.${dlext} "${libdir}/libnumenomics_ffi.${dlext}"
if [[ "${target}" == *-mingw* ]]; then
    install -Dvm 644 "target/${rust_target}/release/libnumenomics_ffi.dll.a" -t "${prefix}/lib"
fi
install -Dvm 644 bindings/numenomics-ffi/include/numenomics.h "${includedir}/numenomics.h"
install -Dvm 644 bindings/numenomics-ffi/include/numenomics_ppl.h "${includedir}/numenomics_ppl.h"
install_license LICENSE
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libnumenomics_ffi", :libnumenomics_ffi),
]

dependencies = [
    # Rust links libgcc_s for unwinding on Linux and FreeBSD.
    # Julia 1.10 ships 1.0.5; build against 1.3.0, the oldest release with
    # artifacts for both libgfortran3 and riscv64/aarch64-freebsd.
    Dependency("CompilerSupportLibraries_jll", v"1.3.0";
               compat="1.0.5",
               platforms=filter(p -> Sys.islinux(p) || Sys.isfreebsd(p), platforms)),
]

build_tarballs(
    ARGS,
    name,
    version,
    sources,
    script,
    platforms,
    products,
    dependencies;
    compilers=[:c, :rust],
    julia_compat="1.10",
)
