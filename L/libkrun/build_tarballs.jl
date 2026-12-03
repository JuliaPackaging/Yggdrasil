using BinaryBuilder

include(joinpath(@__DIR__, "..", "..", "platforms", "macos_sdks.jl"))

name = "libkrun"
version = v"1.19.8"

sources = [
    GitSource("https://github.com/libkrun/libkrun.git",
              "c4d283c233bc0ae1993c289ec2a1b4da2242f1f8"; tag="v$(version)"),
    DirectorySource("./bundled"),
]

# On Linux with the built-in init for the guest, statically linked.  For macOS there is no
# Linux toolchain here, so without it (`init-blob`): a program that runs a VM there supplies
# the init itself, as `init.krun` with `krun_fs_add_overlay_file`.
script = raw"""
cd ${WORKSPACE}/srcdir/libkrun
atomic_patch -p1 ../patches/build-rs-target-os.patch
atomic_patch -p1 ../patches/tsi-dgram-connected.patch
atomic_patch -p1 ../patches/macos-no-posix-acl.patch

features=(--features blk,net)
if [[ "${target}" == *-apple-darwin* ]]; then
    features+=(--no-default-features)
fi
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="${RUSTFLAGS} -C target-feature=-crt-static"
    # for `statx`, which musl has since 1.2.5
    export RUST_LIBC_UNSTABLE_MUSL_V1_2_3=1
fi
cargo build --release --locked --target=${rust_target} -p libkrun "${features[@]}"

if [[ "${target}" == *-apple-darwin* ]]; then
    install -Dvm 755 target/${rust_target}/release/libkrun.${dlext} ${libdir}/libkrun.1.${dlext}
    ln -s libkrun.1.${dlext} ${libdir}/libkrun.${dlext}
else
    install -Dvm 755 target/${rust_target}/release/libkrun.${dlext} ${libdir}/libkrun.so.1.19.8
    ln -s libkrun.so.1.19.8 ${libdir}/libkrun.so.1
    ln -s libkrun.so.1 ${libdir}/libkrun.so
fi
install -Dvm 644 include/libkrun.h ${includedir}/libkrun.h
install_license LICENSE
"""

# Hypervisor.framework's IPA size functions and `freadlink` are from macOS 13, and libkrun
# needs macOS 14.
sources, script = require_macos_sdk("14.0", sources, script)

# KVM on x86_64 and aarch64 Linux, Hypervisor.framework on Apple silicon.  (libkrun also
# supports riscv64 Linux, for which there is no Rust toolchain here.)
platforms = filter(supported_platforms()) do p
    (Sys.islinux(p) && arch(p) in ("x86_64", "aarch64")) ||
    (Sys.isapple(p) && arch(p) == "aarch64")
end

products = [
    LibraryProduct("libkrun", :libkrun),
]

dependencies = [
    # loaded by libkrun at run time, by name; libkrunfw 6 is for libkrun 2
    RuntimeDependency("libkrunfw_jll"; compat="5.6.4"),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               compilers=[:c, :rust], julia_compat="1.6")
