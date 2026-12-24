using BinaryBuilder

name = "uv"
version = v"0.14.0"

url = "https://github.com/astral-sh/uv/releases/download/$(version)"

# Upstream's prebuilt executables. uv needs a newer Rust than BinaryBuilder has
# (`rust-version` in uv's `Cargo.toml`), so it can't be built from source here yet.
# Linux uses upstream's static musl builds, except powerpc64le, which upstream
# only builds for glibc.
sources = [
    # The release archives don't include the license
    GitSource("https://github.com/astral-sh/uv.git", "5fa93ac02c84eea0a6dd6eb672562b94d79a75a6"; unpack_target="repo"),
    FileSource("$(url)/uv-aarch64-apple-darwin.tar.gz",
               "9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1"; filename="uv-aarch64-apple-darwin20.tar.gz"),
    FileSource("$(url)/uv-x86_64-apple-darwin.tar.gz",
               "07fdb9ee2c47f75a690aa112499a47795d16f4d4c6003e1fb039d129a7f75f45"; filename="uv-x86_64-apple-darwin14.tar.gz"),
    FileSource("$(url)/uv-i686-pc-windows-msvc.zip",
               "47fc25bc672b9c1616e00fb3503ea22187c0d7503d1aab2d9b8d5c8db835844a"; filename="uv-i686-w64-mingw32.zip"),
    FileSource("$(url)/uv-x86_64-pc-windows-msvc.zip",
               "4599e5fcab7f4eb1c1524c2ead0a95f825971b5d32015cdc22477193b4b7e27f"; filename="uv-x86_64-w64-mingw32.zip"),
    FileSource("$(url)/uv-aarch64-unknown-linux-musl.tar.gz",
               "b2e6fd5c9810c7a510850c23d53b673c46c38cbdf88c20c20a4e2f2fcc6c699c"; filename="uv-aarch64-linux-gnu.tar.gz"),
    FileSource("$(url)/uv-aarch64-unknown-linux-musl.tar.gz",
               "b2e6fd5c9810c7a510850c23d53b673c46c38cbdf88c20c20a4e2f2fcc6c699c"; filename="uv-aarch64-linux-musl.tar.gz"),
    FileSource("$(url)/uv-arm-unknown-linux-musleabihf.tar.gz",
               "6a9d25c338673a400c2ad8452c8834f4d94925a99fc41f6e7acd39c76c30a008"; filename="uv-armv6l-linux-gnueabihf.tar.gz"),
    FileSource("$(url)/uv-arm-unknown-linux-musleabihf.tar.gz",
               "6a9d25c338673a400c2ad8452c8834f4d94925a99fc41f6e7acd39c76c30a008"; filename="uv-armv6l-linux-musleabihf.tar.gz"),
    FileSource("$(url)/uv-armv7-unknown-linux-musleabihf.tar.gz",
               "0299779ce210612c5f2aed1805fca5911fb96b4caa67db38508c9204d61c0d78"; filename="uv-armv7l-linux-gnueabihf.tar.gz"),
    FileSource("$(url)/uv-armv7-unknown-linux-musleabihf.tar.gz",
               "0299779ce210612c5f2aed1805fca5911fb96b4caa67db38508c9204d61c0d78"; filename="uv-armv7l-linux-musleabihf.tar.gz"),
    FileSource("$(url)/uv-i686-unknown-linux-musl.tar.gz",
               "c9750f5c1d7889ee8157e430534c5a4b77d5aa0edab51c29f46a64a483b295fb"; filename="uv-i686-linux-gnu.tar.gz"),
    FileSource("$(url)/uv-i686-unknown-linux-musl.tar.gz",
               "c9750f5c1d7889ee8157e430534c5a4b77d5aa0edab51c29f46a64a483b295fb"; filename="uv-i686-linux-musl.tar.gz"),
    FileSource("$(url)/uv-powerpc64le-unknown-linux-gnu.tar.gz",
               "8b3bb3cfd3f9f97ec15333b8c6d3eda7f56cae61b07ef5dac6553952cd8730be"; filename="uv-powerpc64le-linux-gnu.tar.gz"),
    FileSource("$(url)/uv-riscv64gc-unknown-linux-musl.tar.gz",
               "80af2b8e2d3f9aae305a80160ea36b8383615be13ce3cbfc741da9f5e862a377"; filename="uv-riscv64-linux-gnu.tar.gz"),
    FileSource("$(url)/uv-x86_64-unknown-linux-musl.tar.gz",
               "faea6f7a44be208b108a0356a889cad02491e558920276c8622cf8c9d2caca08"; filename="uv-x86_64-linux-gnu.tar.gz"),
    FileSource("$(url)/uv-x86_64-unknown-linux-musl.tar.gz",
               "faea6f7a44be208b108a0356a889cad02491e558920276c8622cf8c9d2caca08"; filename="uv-x86_64-linux-musl.tar.gz"),
]

script = raw"""
cd ${WORKSPACE}/srcdir
if [[ "${target}" == *-mingw* ]]; then
    unzip -d uv uv-${target}.zip
else
    mkdir uv
    tar -xzf uv-${target}.tar.gz -C uv --strip-components=1
fi
install -Dvm 755 uv/uv${exeext} uv/uvx${exeext} -t "${bindir}"
install_license repo/LICENSE-APACHE repo/LICENSE-MIT
"""

# Every platform that upstream publishes an executable for (no FreeBSD)
platforms = [
    Platform("x86_64", "macos"),
    Platform("aarch64", "macos"),
    Platform("i686", "windows"),
    Platform("x86_64", "windows"),
    Platform("i686", "linux"),
    Platform("x86_64", "linux"),
    Platform("aarch64", "linux"),
    Platform("armv6l", "linux"),
    Platform("armv7l", "linux"),
    Platform("powerpc64le", "linux"),
    Platform("riscv64", "linux"),
    Platform("i686", "linux"; libc="musl"),
    Platform("x86_64", "linux"; libc="musl"),
    Platform("aarch64", "linux"; libc="musl"),
    Platform("armv6l", "linux"; libc="musl"),
    Platform("armv7l", "linux"; libc="musl"),
]

products = [
    ExecutableProduct("uv", :uv),
    ExecutableProduct("uvx", :uvx),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", lazy_artifacts=true)
