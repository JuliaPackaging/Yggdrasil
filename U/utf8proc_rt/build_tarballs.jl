using BinaryBuilder, Pkg

# A drop-in replacement for utf8proc: the library has the same name, soname and functions.
name = "utf8proc_rt"
version = v"1.0.0"

sources = [
    GitSource("https://github.com/eschnett/utf8proc.rt.git",
              "f11d15fb1576ebedcc0436d446b7228d2243d155"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/utf8proc.rt/rust
RUSTFLAGS=""
if [[ "${target}" == *-musl* ]]; then
    # Without this, Rust can't make shared libraries for musl.
    RUSTFLAGS+=" -C target-feature=-crt-static"
fi
if [[ "${target}" == *-linux-* || "${target}" == *-freebsd* ]]; then
    # Rust links to libgcc_s for unwinding. Link that statically, so that the library needs only libc, like utf8proc.
    # CompilerSupportLibraries_jll has libgcc_s for all platforms only from Julia 1.12 on.
    cat > ${WORKSPACE}/srcdir/linker <<'EOF'
#!/bin/bash
args=()
for arg; do
    if [[ "${arg}" == -lgcc_s ]]; then args+=(-lgcc_eh -lgcc); else args+=("${arg}"); fi
done
exec ${CC} "${args[@]}"
EOF
    chmod +x ${WORKSPACE}/srcdir/linker
    RUSTFLAGS+=" -C linker=${WORKSPACE}/srcdir/linker"
fi
export RUSTFLAGS
cargo rustc --release --locked --lib -p c_api --crate-type=cdylib
cd target/${rust_target}/release

# These are the file names of utf8proc.
if [[ "${target}" == *-mingw* ]]; then
    install -Dvm 755 utf8proc.dll "${libdir}/libutf8proc.dll"
    install -Dvm 644 libutf8proc.dll.a -t "${prefix}/lib"
elif [[ "${target}" == *-apple-* ]]; then
    install -Dvm 755 libutf8proc.dylib "${libdir}/libutf8proc.3.dylib"
    ln -sv libutf8proc.3.dylib "${libdir}/libutf8proc.dylib"
else
    install -Dvm 755 libutf8proc.so "${libdir}/libutf8proc.so.3.3.0"
    ln -sv libutf8proc.so.3.3.0 "${libdir}/libutf8proc.so.3"
    ln -sv libutf8proc.so.3.3.0 "${libdir}/libutf8proc.so"
fi

cd ${WORKSPACE}/srcdir/utf8proc.rt
install -Dvm 644 rust/c_api/include/utf8proc.h -t "${includedir}"
install -Dvm 644 rust/c_api/libutf8proc.pc -t "${prefix}/lib/pkgconfig"
install_license LICENSE third_party/utf8proc-LICENSE.md data/UNICODE-LICENSE.txt
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libutf8proc", :libutf8proc),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", compilers=[:c, :rust])
