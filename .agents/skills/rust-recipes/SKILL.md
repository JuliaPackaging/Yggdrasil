---
name: rust-recipes
description: Rules for Yggdrasil recipes built with Rust. Use when a build_tarballs.jl passes :rust in compilers, or its script runs cargo or rustc.
---

# Rust packages

```julia
script = raw"""
cd ${WORKSPACE}/srcdir/package-*
cargo build --release --locked
install -Dvm 755 "target/${rust_target}/release/executable${exeext}" -t "${bindir}"
install_license LICENSE
"""

platforms = supported_platforms()

build_tarballs(...; compilers=[:c, :rust])
```

- **Platforms**: start from `supported_platforms()`. Older recipes exclude platforms the Rust toolchain of their time could not target; don't copy those exclusions. Exclude a platform only for a failure seen in the build log, and say what fails.
- **Toolchain**: leave `preferred_rust_version` unset to get the newest toolchain. Those before 1.97 have no riscv64 or aarch64 FreeBSD target and fail with `Requested Rust toolchain … not available on platform …`. Set an older one only when the code needs it.
- **Lock file**: when upstream commits `Cargo.lock`, build with `--locked`, so the build uses the dependency versions upstream tested instead of resolving new ones.
- **Output**: BinaryBuilder sets `CARGO_BUILD_TARGET`, so Cargo writes to `target/${rust_target}/release`.
- **Build tools**: a binary that must run during the build is built for the host: `env -u CARGO_BUILD_TARGET -u rust_target ${MACHTYPE}-cargo build …`.

## Shared libraries

- **Crate type**: when the crate does not declare `crate-type = ["cdylib"]`, build one with `cargo rustc --release --lib --crate-type=cdylib`. Cargo writes `libfoo.so`, `libfoo.dylib` or `foo.dll` to `target/${rust_target}/release`.
- **musl**: Rust's musl targets link the C runtime statically, which rules out a cdylib (`cannot produce cdylib … as the target … does not support these crate types`). Link it dynamically there:

    ```bash
    if [[ "${target}" == *-musl* ]]; then
        export RUSTFLAGS="-C target-feature=-crt-static"
    fi
    ```

- **Windows name**: Rust names the DLL `foo.dll`, without the `lib` prefix it uses elsewhere, and the linker records that name in the DLL and in its import library. Ship it as `libfoo.dll`, like other JLLs. Renaming the file is not enough: what links against the DLL would still ask for `foo.dll` when it loads. Give the linker a `.def` file with the name, and install the import library so that `-lfoo` works:

    ```bash
    RUSTC_ARGS=()
    if [[ "${target}" == *-mingw* ]]; then
        echo "LIBRARY libfoo.dll" > dllname.def
        RUSTC_ARGS+=(-C link-arg=${PWD}/dllname.def)
    fi
    cargo rustc --release --locked --lib -- "${RUSTC_ARGS[@]}"
    install -Dvm 755 target/${rust_target}/release/*foo.${dlext} "${libdir}/libfoo.${dlext}"
    if [[ "${target}" == *-mingw* ]]; then
        install -Dvm 644 target/${rust_target}/release/libfoo.dll.a -t "${prefix}/lib"
    fi
    ```
