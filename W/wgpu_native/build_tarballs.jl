using BinaryBuilder

name = "wgpu_native"
upstream_version = "29.0.1.1"
# Upstream's 4th version part is wgpu-native's own patch number,
# so fold it into the patch number: a.b.c.d -> a.b.(100c + d)
version = v"29.0.101"

sources = [
    GitSource("https://github.com/gfx-rs/wgpu-native.git",
              "6aed50955d934ac36049ba8d002034841633ae02"; tag="v$(upstream_version)"),
    # git submodule `ffi/webgpu-headers`
    GitSource("https://github.com/webgpu-native/webgpu-headers.git",
              "673658bc2bd70ec39fc55ebe6bb0173cf6d0a603"),
]

# Upstream's build reads `WGPU_NATIVE_VERSION` for `wgpuGetVersion()` to report
script = "export WGPU_NATIVE_VERSION=v$(upstream_version)\n" * raw"""
cd ${WORKSPACE}/srcdir/wgpu-native
rmdir -v ffi/webgpu-headers
mv -v ../webgpu-headers ffi/

# `build.rs` runs `bindgen`, which `dlopen`s libclang. Build scripts are compiled
# for the musl host, statically by default, and static musl can't `dlopen`.
# So link host artifacts dynamically, against the rootfs musl (the one in the
# toolchain sysroot is too old for the Rust standard library).
mkdir -pv ${WORKSPACE}/host-libc
ln -sv /lib/libc.musl-x86_64.so.1 ${WORKSPACE}/host-libc/libc.so
cat > ${WORKSPACE}/host-rustc-wrapper <<EOF
#!/bin/bash
rustc="\$1"; shift
if [[ " \$* " == *" --target "* || " \$* " == *" --target="* ]]; then
    exec "\$rustc" "\$@"
else
    exec "\$rustc" "\$@" -C target-feature=-crt-static -L native=${WORKSPACE}/host-libc
fi
EOF
chmod -v +x ${WORKSPACE}/host-rustc-wrapper
export RUSTC_WRAPPER=${WORKSPACE}/host-rustc-wrapper
export LIBCLANG_PATH=/opt/${MACHTYPE}/lib
export BINDGEN_EXTRA_CLANG_ARGS="--sysroot=/opt/${target}/${target}/sys-root"

# `build.rs` passes `-isysroot $(xcrun --sdk macosx --show-sdk-path)` to clang, but
# BinaryBuilder's `xcrun` prints `macosx` there instead of a path. Bindgen appends
# the extra arguments, and the last `-isysroot` wins.
if [[ "${target}" == *-apple-* ]]; then
    export BINDGEN_EXTRA_CLANG_ARGS="${BINDGEN_EXTRA_CLANG_ARGS} -isysroot ${SDKROOT}"
fi

# Needed to build a shared library on musl, https://github.com/rust-lang/cargo/issues/8607
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

cargo build --release --locked

install -Dvm 0644 ffi/webgpu-headers/webgpu.h ffi/wgpu.h -t ${includedir}/webgpu
install -Dvm 0755 target/${rust_target}/release/*wgpu_native.${dlext} -t ${libdir}
install_license LICENSE.APACHE LICENSE.MIT ffi/webgpu-headers/LICENSE
"""

platforms = supported_platforms()

products = [
    LibraryProduct(["libwgpu_native", "wgpu_native"], :libwgpu_native),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               compilers=[:c, :rust], julia_compat="1.6")
