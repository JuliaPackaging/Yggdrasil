# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/openssl-*/

# This build system does not like llvm-ranlib
if [[ ${target} == *darwin* ]]; then
    export RANLIB=/opt/${target}/bin/${target}-ranlib
fi

# Manual translation of BB $target to Configure-target, see `./Configure --help`
function translate_target()
{
    if [[ ${target} == x86_64-linux* ]]; then
        echo linux-x86_64
    elif [[ ${target} == i686-linux* ]]; then
        echo linux-x86
    elif [[ ${target} == arm-linux* ]]; then
        echo linux-armv4
    elif [[ ${target} == aarch64-linux* ]]; then
        echo linux-aarch64
    elif [[ ${target} == powerpc64le-linux* ]]; then
        echo linux-ppc64le
    elif [[ ${target} == x86_64-apple-darwin* ]]; then
        echo darwin64-x86_64-cc
    elif [[ ${target} == aarch64-apple-darwin* ]]; then
        echo darwin64-arm64-cc
    elif [[ ${target} == x86_64-unknown-freebsd* ]]; then
        echo BSD-x86_64
    elif [[ ${target} == aarch64-unknown-freebsd* ]]; then
        echo BSD-aarch64
    elif [[ ${target} == x86_64*mingw* ]]; then
        echo mingw64
    elif [[ ${target} == i686*mingw* ]]; then
        echo mingw
    else
        if [[ ${nbits} == 32 ]]; then
            echo linux-generic32
        else
            echo linux-generic64
        fi
    fi
}

if [[ ${target} == *mingw* ]]; then
   # Our mingw32 headers are too old; we need to define `SIO_UDP_NETRESET` manually
   # (This constant is `0x80000000 | 0x18000000 | 15`.)
   export CFLAGS='-DSIO_UDP_NETRESET=2550136847UL'

   # Don't bake build-machine paths (`/workspace/destdir/...`) into OPENSSLDIR,
   # ENGINESDIR and MODULESDIR on Windows.  With `OSSL_WINCTX` (OpenSSL >= 3.4)
   # they are read at runtime from the registry key
   # `HKLM\SOFTWARE\WOW6432Node\OpenSSL-<major>.<minor>-julia` instead, as the
   # upstream installer does; see NOTES-WINDOWS.md.  `OPENSSL_CONF` and
   # `OPENSSL_MODULES` still work as before.
   WINCTX_FLAGS="-DOSSL_WINCTX=julia"
fi

./Configure shared --prefix=$prefix --libdir=${libdir} $(translate_target) ${WINCTX_FLAGS}
make -j${nproc}
make install_sw

# Manually delete static libraries, not possible to skip them:
# <https://github.com/openssl/openssl/issues/8823>.
rm -v ${libdir}/lib{crypto,ssl}.a
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# Dependencies that must be installed before this package can be built
dependencies = Dependency[
]
