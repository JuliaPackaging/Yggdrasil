using BinaryBuilder

name = "wgpu_native"
upstream_version = "29.0.1.1"
# Upstream's 4th version part is wgpu-native's own patch number,
# so fold it into the patch number: a.b.c.d -> a.b.(100c + d)
version = v"29.0.101"

sources = [
    GitSource("https://github.com/gfx-rs/wgpu-native.git",
              "6aed50955d934ac36049ba8d002034841633ae02"),
    # git submodule `ffi/webgpu-headers`
    GitSource("https://github.com/webgpu-native/webgpu-headers.git",
              "673658bc2bd70ec39fc55ebe6bb0173cf6d0a603"),
]

script = "export WGPU_NATIVE_VERSION=v$(upstream_version)\n" * raw"""
cd ${WORKSPACE}/srcdir/wgpu-native
rmdir ffi/webgpu-headers
mv ../webgpu-headers ffi/

# `build.rs` runs `bindgen`, which `dlopen`s libclang. Build scripts are compiled
# for the musl host, statically by default, and static musl can't `dlopen`.
# So link host artifacts dynamically, against the rootfs musl (the one in the
# toolchain sysroot is too old for the Rust standard library).
mkdir -p ${WORKSPACE}/host-libc
ln -s /lib/libc.musl-x86_64.so.1 ${WORKSPACE}/host-libc/libc.so
cat > ${WORKSPACE}/host-rustc-wrapper <<EOF
#!/bin/bash
rustc="\$1"; shift
if [[ " \$* " == *" --target "* || " \$* " == *" --target="* ]]; then
    exec "\$rustc" "\$@"
else
    exec "\$rustc" "\$@" -C target-feature=-crt-static -L native=${WORKSPACE}/host-libc
fi
EOF
chmod +x ${WORKSPACE}/host-rustc-wrapper
export RUSTC_WRAPPER=${WORKSPACE}/host-rustc-wrapper
export LIBCLANG_PATH=/opt/${MACHTYPE}/lib
export BINDGEN_EXTRA_CLANG_ARGS="--sysroot=/opt/${target}/${target}/sys-root"

# `build.rs` runs `xcrun --sdk macosx --show-sdk-path`, for which BinaryBuilder's
# `xcrun` prints `macosx`: make it print the SDK path instead
if [[ "${target}" == *-apple-* ]]; then
    sed -i 's|sdk_path="${2}"|sdk_path="${SDKROOT}"|' /opt/bin/${bb_full_target}/xcrun
fi

# Needed to build a shared library on musl, https://github.com/rust-lang/cargo/issues/8607
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

cargo build --release --locked

install -Dvm 0644 ffi/webgpu-headers/webgpu.h ffi/wgpu.h -t ${includedir}/webgpu
if [[ "${target}" == *-mingw* ]]; then
    install -Dvm 0755 target/${rust_target}/release/wgpu_native.${dlext} ${libdir}/wgpu_native.${dlext}
else
    install -Dvm 0755 target/${rust_target}/release/libwgpu_native.${dlext} ${libdir}/libwgpu_native.${dlext}
fi
install_license LICENSE.APACHE LICENSE.MIT
"""

platforms = supported_platforms()

products = [
    LibraryProduct(["libwgpu_native", "wgpu_native"], :libwgpu_native),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               compilers=[:c, :rust], julia_compat="1.6")
