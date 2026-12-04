# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "Python"
version = v"3.13.14"

# Collection of sources required to build Python
sources = [
    ArchiveSource("https://www.python.org/ftp/python/$(version)/$(name)-$(version).tar.xz",
                  "639e43243c620a308f968213df9e00f2f8f62332f7adbaa7a7eeb9783057c690"),
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
# Python's autoconf scripts use non-default macros
apk add autoconf-archive

# Having a global `python3` screws things up a bit, so get rid of that
rm -f $(which python3)

# We need these for the host python build
apk update
apk add zlib-dev libffi-dev

# Create fake `arch` command:
echo '#!/bin/bash' >> /usr/bin/arch
if [[ "${target}" == *-apple-* ]]; then
    echo 'echo i386'  >> /usr/bin/arch
else
    echo 'echo `echo $target | cut -d - -f 1`'  >> /usr/bin/arch
fi
chmod +x /usr/bin/arch

# Patch out cross compile limitations
cd ${WORKSPACE}/srcdir/Python-*/
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/cross_compile_configure_ac.patch

autoreconf -i

# Next, build host version
mkdir build_host && cd build_host

# Override `bb_target`, `CC`, etc... to give this `./configure` the impression
# that we are actually targeting `${MACHTYPE}` and not `${target}`
# Confine pkg-config to the rootfs: ${prefix}/lib/pkgconfig has the *target's*
# bzip2.pc/liblzma.pc, and PKG_CHECK_MODULES feeds their -L flags to the host
# compiler ("cannot find -lbz2").  3.11 skipped such modules via setup.py; 3.12
# builds them from configure-generated Makefile rules, so the build fails.
bb_target=${MACHTYPE} CC=${HOSTCC} CPPFLAGS=-I/usr/include LDFLAGS="-L/lib -L/usr/lib" \
    PKG_CONFIG_PATH="" PKG_CONFIG_LIBDIR="/usr/lib/pkgconfig:/usr/share/pkgconfig" \
    PKG_CONFIG_SYSROOT_DIR="" \
    ../configure --host="${MACHTYPE}" --build="${MACHTYPE}"
make -j${nproc} python sharedmods
build_python="$PWD/python"

# Next, build target version
cd ${WORKSPACE}/srcdir/Python-*/
mkdir build_target && cd build_target

export CPPFLAGS="${CPPFLAGS} -I${prefix}/include"
export LDFLAGS="${LDFLAGS} -L${prefix}/lib -L${prefix}/lib64"

conf_args=()
conf_args+=(--with-build-python="${build_python}")
conf_args+=(--enable-shared)
conf_args+=(--disable-ipv6)
conf_args+=(--with-ensurepip=no)
conf_args+=(--disable-test-modules)
conf_args+=(--with-system-expat)
conf_args+=(--with-system-libmpdec)
# PGO runs the target interpreter, which is not executable on the build host.
conf_args+=(--disable-optimizations)
conf_args+=(ac_cv_file__dev_ptmx=no)
conf_args+=(ac_cv_file__dev_ptc=no)
conf_args+=(ac_cv_have_chflags=no)

../configure --prefix="${prefix}" --host="${target}" --build="${MACHTYPE}" "${conf_args[@]}"

make -j${nproc}
make install

install_license ${WORKSPACE}/srcdir/Python-*/LICENSE
"""

# CPython guards newer APIs with `__builtin_available` (up to macOS 10.15, for
# `posix_spawn` setsid). Below that target clang emits calls to the compiler-rt
# helper `__isPlatformVersionAtLeast`, which is left unresolved and makes the
# interpreter segfault at startup.
# https://github.com/JuliaPackaging/Yggdrasil/issues/14491
sources, script = require_macos_sdk("10.15", sources, script)

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# Disable windows for now, until we can sort through all of these patches
# and choose the ones that we need:
# https://github.com/msys2/MINGW-packages/tree/1e753359d9b55a46d9868c3e4a31ad674bf43596/mingw-w64-python3
filter!(!Sys.iswindows, platforms)

# The products that we will ensure are always built
products = Product[
    ExecutableProduct("python3", :python),
    LibraryProduct("libpython3", :libpython),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("Expat_jll"; compat="2.6.5"),
    Dependency("Bzip2_jll"; compat="1.0.9"),
    Dependency("Libffi_jll"; compat="~3.4.7"),
    Dependency("LibMPDec_jll"; compat="2.5.2"),
    Dependency("SQLite_jll"; compat="3.54.0"),
    Dependency("Zlib_jll"),
    Dependency("XZ_jll"),
    Dependency("OpenSSL_jll"; compat="3.0.16"),
]

init_block = raw"""
ENV["PYTHONHOME"] = artifact_dir
"""

# Build the tarballs, and possibly a `build.jl` as well.
# Python 3.12 uses C11 thread-local storage (`_Thread_local` in
# pycore_pystate.h). BinaryBuilder's default GCC 4.8.5 defaults to gnu89 and
# fails with "unknown type name '_Thread_local'"; GCC >= 5 defaults to gnu11.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               init_block, julia_compat = "1.6", preferred_gcc_version = v"9")
