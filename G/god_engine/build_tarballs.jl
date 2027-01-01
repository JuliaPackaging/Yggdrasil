# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "god_engine"
version = v"0.3.0"

# The engine of GrammarOfData.jl, which reads a sentence about a table and writes it as SQL.
sources = [
    GitSource("https://github.com/psychometrician/god.git",
              "7b8512f3d073489830dd577f738c2e9353bafcfa"; tag="engine-v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/god

if [[ "${target}" == *-musl* ]]; then
    # A shared library needs the C runtime linked dynamically on musl.
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

RUSTC_ARGS=()
if [[ "${target}" == *-mingw* ]]; then
    # Rust names the DLL without `lib`, and what links against it looks for the name recorded in it.
    echo "LIBRARY libgod_engine.dll" > dllname.def
    RUSTC_ARGS+=(-C link-arg=${PWD}/dllname.def)
fi

cargo build --release --locked -p god-cli --bin god-cli
cargo rustc --release --locked -p god-cli --lib -- "${RUSTC_ARGS[@]}"

install -Dvm 755 "target/${rust_target}/release/god-cli${exeext}" -t "${bindir}"
install -Dvm 755 target/${rust_target}/release/*god_engine.${dlext} "${libdir}/libgod_engine.${dlext}"
if [[ "${target}" == *-mingw* ]]; then
    install -Dvm 644 "target/${rust_target}/release/libgod_engine.dll.a" -t "${prefix}/lib"
fi
install_license LICENSE NOTICE
"""

# CompilerSupportLibraries_jll 1.0.5 has nothing for these two.
platforms = filter(p -> arch(p) != "riscv64" && !(Sys.isfreebsd(p) && arch(p) == "aarch64"), supported_platforms())

products = [
    ExecutableProduct("god-cli", :god_cli),
    LibraryProduct("libgod_engine", :libgod_engine),
]

dependencies = [
    # Rust links to libgcc_s for unwinding on Linux and FreeBSD. Julia 1.10.0 ships version 1.0.5.
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5", platforms=filter(p -> Sys.islinux(p) || Sys.isfreebsd(p), platforms)),
]

# GrammarOfData.jl needs Julia 1.10, and it is the package that uses this one.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", compilers=[:c, :rust])
