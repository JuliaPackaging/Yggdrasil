using BinaryBuilder2

name = "UserNSSandbox"
version = v"2026.12.4"

# Sandbox.jl's user namespace launcher from `deps/`, and what the macOS helper
# (SandboxVM_jll) runs in its Linux VM: the VM's init, and a static mke2fs that formats
# the persist image
sources = [
    GitSource("https://github.com/JuliaContainerization/Sandbox.jl.git",
              "56e1146ab061724a3a9627607b6545435a341689"),
    # v1.47.3
    GitSource("https://github.com/tytso/e2fsprogs.git",
              "da631e117dcf8797bfda0f48bdaa05ac0fbcf7af"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/Sandbox.jl/deps
make -j${nproc}
install -Dvm 755 userns_sandbox ${bindir}/sandbox
install -Dvm 755 sandbox_init ${bindir}/sandbox_init
install_license ${WORKSPACE}/srcdir/Sandbox.jl/LICENSE.md

cd ${WORKSPACE}/srcdir/e2fsprogs
# upstream e186308220, after 1.47.4: libblkid doesn't build against musl on 32-bit targets
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/e2fsprogs-musl-syscall.patch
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
