# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, BinaryBuilderBase, Pkg

name = "systemd"
version = v"259.5"

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/systemd/systemd",
              "b3d8fc43e9cb531d958c17ef2cd93b374bc14e8a"; tag="v$(version.major).$(version.minor)")
]

# Bash recipe for building across all platforms
script = raw"""
# systemd requires glibc >= 2.31 and uses SO_BINDTOIFINDEX, which is missing from the shard's kernel headers.
sysroot="/opt/${target}/${target}/sys-root"
glibc_include=$(dirname "$(realpath "${prefix}/usr/include/sched.h")")
kernel_include=$(dirname "$(dirname "$(realpath "${includedir}/linux/version.h")")")
rsync --archive "${glibc_include}/../../" "${sysroot}/"
rsync --archive "${kernel_include}/" "${sysroot}/usr/include/"

cd systemd
install_license LICENSE.GPL2

# build-time dependencies that aren't packaged as JLLs
apk add coreutils
# pin MarkupSafe to the 2.x series: 3.x only ships an sdist for our Python,
# whose pyproject.toml trips up the sandbox's old pip
pip install jinja2 "markupsafe<3"

# Prefer the replacement glibc for startup objects and indirect links, not the shard's lib64.
meson --cross-file=${MESON_TARGET_TOOLCHAIN} build \
    -Dmode=release \
    -Dc_link_args="['-B${sysroot}/lib/', '-Wl,-rpath-link,${sysroot}/lib']" \
    -Dresolve=false -Dnss-resolve=disabled \
    -Dmachined=false -Dnss-mymachines=disabled \
    -Dnss-myhostname=false -Dnss-systemd=false \
    -Dtests=false
ninja -C build -j${nproc}

# we only care about libsystemd, so install to a temporary prefix and copy what we need
meson install -C build --destdir "/tmp/prefix"
cd /tmp/prefix
# XXX: how is there a workspace/destdir dir there?
#      maybe this is because busybox's realpath doesn't support --relative
cd workspace/destdir
cp -ar lib/lib* $libdir
cp -ar include/* $includedir
cp -ar share/pkgconfig $prefix/share
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
filter!(Sys.islinux, platforms)
filter!(p -> libc(p) == "glibc", platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libsystemd", :libsystemd),
    LibraryProduct("libudev", :libudev)
]

# Dependencies that must be installed before this package can be built.
dependencies = [
    # The 2.35 sysroot is available for every target, including RISC-V.
    BuildDependency(PackageSpec(name = "Glibc_jll", version = "2.35")),
    BuildDependency(PackageSpec(name = "LinuxKernelHeaders_jll", version = "6.9.1")),

    HostBuildDependency("gperf_jll"),

    # libsystemd dependencies
    Dependency("libcap_jll"),
    Dependency("Libgcrypt_jll"),
    Dependency("P11Kit_jll"),
    Dependency("Lz4_jll"),
    Dependency("XZ_jll"),
    Dependency("Zstd_jll"),

    # additional dependencies for building executables
    Dependency("Libmount_jll"),
    #Dependency("Bzip2_jll"),
    #Dependency("Zlib_jll"),
    #Dependency("acl_jll"),
    #Dependency("PCRE2_jll"),
    #Dependency("Glib_jll"),
    #Dependency("Dbus_jll"),
    #Dependency("xkbcommon_jll"),
    #Dependency("OpenSSL_jll"; compat="1.1.10"),
    #Dependency("XSLT_jll"),
    #Dependency("Libbpf_jll"),
    #Dependency("LibCURL_jll"),
    #Dependency("libidn2_jll"),
    #Dependency("libmicrohttpd_jll"),
    #Dependency("Elfutils_jll"),
]

# Build the tarballs, and possibly a `build.jl` as well.
# systemd requires GCC >= 8.4; BinaryBuilder's GCC 8 shard is 8.1.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"9", dont_dlopen=true)
