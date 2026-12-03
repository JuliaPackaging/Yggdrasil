using BinaryBuilder2

name = "UserNSSandbox"
version = v"2026.12.3"

# Sandbox.jl's user namespace launcher from `deps/`, and what the macOS helper
# (SandboxVM_jll) runs in its Linux VM: the VM's init, and a static mke2fs that formats
# the persist image
sources = [
    GitSource("https://github.com/JuliaContainerization/Sandbox.jl.git",
              "756c4cf2f40fa83a2a2536489149c6f313559524"),
    ArchiveSource("https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v1.47.3/e2fsprogs-1.47.3.tar.xz",
                  "857e6ef800feaa2bb4578fbc810214be5d3c88b072ea53c5384733a965737329"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/Sandbox.jl/deps
make -j${nproc}
install -Dvm 755 userns_sandbox ${bindir}/sandbox
install -Dvm 755 sandbox_init ${bindir}/sandbox_init
install_license ${WORKSPACE}/srcdir/Sandbox.jl/LICENSE.md

cd ${WORKSPACE}/srcdir/e2fsprogs-*
# its build tools run on the build machine
export BUILD_CC=${HOSTCC}
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} --disable-nls \
    --disable-fsck --disable-uuidd --disable-debugfs --disable-imager --disable-resizer \
    --disable-defrag --disable-tdb --disable-backtrace --disable-fuse2fs \
    --without-libarchive LDFLAGS=-static
make -j${nproc} libs
make -j${nproc} -C misc mke2fs
install -Dvm 755 misc/mke2fs ${bindir}/mke2fs
install_license NOTICE
"""

# User namespaces and overlayfs are Linux-only
platforms = filter(Sys.islinux, supported_platforms())

# Sandbox.jl looks the binaries up by these names
products = [
    ExecutableProduct("sandbox", :sandbox),
    ExecutableProduct("sandbox_init", :sandbox_init),
    ExecutableProduct("mke2fs", :mke2fs),
]

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    julia_compat = "1.6",
)
