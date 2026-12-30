using BinaryBuilder

name = "uv"
# The newest uv whose `rust-version` (1.97.0) BinaryBuilder's Rust toolchain meets.
# Newer releases need Rust >= 1.98.
version = v"0.13.8"

sources = [
    GitSource("https://github.com/astral-sh/uv.git", "3d97a6aad5ad989c1b4fc89406d54f0dce370b72"; tag="$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/uv
cargo build --release --locked --bin uv --bin uvx
install -Dvm 755 target/${rust_target}/release/uv${exeext} target/${rust_target}/release/uvx${exeext} -t "${bindir}"
install_license LICENSE-APACHE LICENSE-MIT
"""

platforms = supported_platforms()

products = [
    ExecutableProduct("uv", :uv),
    ExecutableProduct("uvx", :uvx),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", compilers=[:c, :rust], lock_microarchitecture=false)
