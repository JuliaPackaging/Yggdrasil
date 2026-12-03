using BinaryBuilder

name = "libkrunfw"
version = v"5.6.4"

# The guest kernel, as upstream builds it: on Linux, the library that libkrun loads; for
# macOS, a C file holding the aarch64 kernel, which only needs compiling.  Its source is
# https://github.com/libkrun/linux at tag v5.6.4-6.12.115, configured with the files
# config-libkrunfw_* from https://github.com/libkrun/libkrunfw at tag v5.6.4.
release = "https://github.com/libkrun/libkrunfw/releases/download/v$(version)"
sources = [
    ArchiveSource("$(release)/libkrunfw-prebuilt-aarch64.tgz",
                  "db126ed9775e0f92fc910a90a8b7ff52bdf55644b5edc75977115f81603e48c9";
                  unpack_target="macos"),
    ArchiveSource("$(release)/libkrunfw-x86_64.tgz",
                  "25a5554137dcc11dd71246627264f67539154ee783aa8450acfa79139e802e64";
                  unpack_target="linux-x86_64"),
    ArchiveSource("$(release)/libkrunfw-aarch64.tgz",
                  "c031d9b582b766b921701e2427c0feb318e63c38207796ef196b613f311de98e";
                  unpack_target="linux-aarch64"),
]

script = raw"""
cd ${WORKSPACE}/srcdir
mkdir -p ${libdir}
if [[ "${target}" == *-apple-darwin* ]]; then
    ${CC} -fPIC -O2 -DABI_VERSION=5 -shared -o ${libdir}/libkrunfw.5.${dlext} macos/libkrunfw/kernel.c \
        -Wl,-install_name,@rpath/libkrunfw.5.${dlext}
    ln -s libkrunfw.5.${dlext} ${libdir}/libkrunfw.${dlext}
else
    # The kernel and two functions that return it, without any library dependency, so the
    # same file serves glibc and musl
    install -Dvm 755 linux-${target%%-*}/lib/*-linux-gnu/libkrunfw.so.5.6.4 ${libdir}/libkrunfw.so.5.6.4
    ln -s libkrunfw.so.5.6.4 ${libdir}/libkrunfw.so.5
    ln -s libkrunfw.so.5 ${libdir}/libkrunfw.so
fi
install_license macos/libkrunfw/LICENSE-GPL-2.0-only macos/libkrunfw/LICENSE-LGPL-2.1-only
"""

# Where libkrun 1.x runs: KVM on x86_64 and aarch64 Linux, and Hypervisor.framework on
# Apple silicon.  (riscv64 Linux too, but there is no Rust toolchain for libkrun there.)
platforms = filter(supported_platforms()) do p
    (Sys.islinux(p) && arch(p) in ("x86_64", "aarch64")) ||
    (Sys.isapple(p) && arch(p) == "aarch64")
end

products = [
    LibraryProduct("libkrunfw", :libkrunfw),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")
