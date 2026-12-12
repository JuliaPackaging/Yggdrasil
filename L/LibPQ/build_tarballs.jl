# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "LibPQ"
version = v"16.16"
tzcode_version = "2026b"

# Collection of sources required to build LibPQ
sources = [
    GitSource(
        "https://github.com/postgres/postgres.git",
        "c0534eb02de050ac1035ad7b3ad7c3f02980f153";
        tag="REL_$(version.major)_$(version.minor)",
    ),
    ArchiveSource(
        "https://data.iana.org/time-zones/releases/tzcode$tzcode_version.tar.gz",
        "37e9ed8427f5d3521c22fc58e293cbfb043d70eedf1003870b33f363f61ca344",
        unpack_target="zic-build",
    ),
]

# Bash recipe for building across all platforms
# NOTE: readline and zlib are not used by libpq
script = raw"""
cd zic-build
make CC=$BUILD_CC VERSION_DEPS= zic
mv zic ../ && cd ../ && rm -rf zic-build
export ZIC=$WORKSPACE/srcdir/zic
export PATH=$WORKSPACE/srcdir:$PATH
# We need `__STDC_WANT_LIB_EXT1__` for `memset_s` on macOS
export CFLAGS="-std=c11 -D__STDC_WANT_LIB_EXT1__"

cd postgres

if [[ ${target} == *-apple-* ]]; then
    ./configure --prefix=${prefix} \
        --build=${MACHTYPE} \
        --host=${target} \
        --with-includes=${includedir} \
        --with-libraries=${libdir} \
        --without-readline \
        --without-zlib \
        --with-ssl=openssl \
        "${FLAGS[@]}"

    make -C src/interfaces/libpq -j${nproc}
    make -C src/interfaces/libpq install
    make -C src/include install

    # Delete static library
    rm -v ${prefix}/lib/libpq.a

else
    meson setup meson_build --prefix=$prefix \
        --cross-file="${MESON_TARGET_TOOLCHAIN}" \
        --bindir=${bindir} \
        --libdir=${libdir} \
        --includedir=${includedir} \
        -Dssl=openssl \
        -Dzlib=disabled \
        -Dreadline=disabled \
        -Dtap_tests=disabled \
        -Dplpython=disabled \
        -Dplperl=disabled \
        -Dnls=disabled

    cd meson_build
    ninja -j${nproc}

    # Meson can't build only the client, and `ninja install` would ship the
    # whole server (`postgres`, `initdb`, contrib modules, ...), so stage the
    # install and keep only what the `./configure` build above ships.
    # DESTDIR keeps `${prefix}` in `libpq.pc` pointing at the real prefix.
    staging=${WORKSPACE}/staging
    DESTDIR=${staging} ninja install
    cd ../

    # The whole tree, as `make -C src/include install` installs it: CMake's
    # FindPostgreSQL before 3.20 requires the server header `catalog/pg_type.h`
    mkdir -pv ${includedir}
    cp -av ${staging}${includedir}/. ${includedir}/
    if [[ ${target} == *-mingw* ]]; then
        install -Dvm 755 ${staging}${libdir}/libpq.${dlext} ${libdir}/libpq.${dlext}
        install -Dvm 644 ${staging}${libdir}/libpq.dll.a ${prefix}/lib/libpq.dll.a
    else
        mkdir -pv ${libdir}
        cp -av ${staging}${libdir}/libpq.${dlext}* ${libdir}/
    fi
    # Meson installs pkg-config files in `libdata/pkgconfig` on FreeBSD
    if [[ ${target} == *-freebsd* ]]; then
        pcdir=${prefix}/libdata/pkgconfig
    else
        pcdir=${libdir}/pkgconfig
    fi
    install -Dvm 644 ${staging}${pcdir}/libpq.pc ${pcdir}/libpq.pc
    install -Dvm 644 ${staging}${prefix}/share/postgresql/pg_service.conf.sample ${prefix}/share/postgresql/pg_service.conf.sample
fi

install_license COPYRIGHT
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libpq", :LIBPQ_HANDLE)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    HostBuildDependency("Bison_jll"),
    Dependency("OpenSSL_jll"; compat="3.0.16"),
    Dependency("Kerberos_krb5_jll"; compat="1.21.3", platforms=filter(p -> Sys.islinux(p) || Sys.isfreebsd(p), platforms)),
    Dependency("ICU_jll"; compat="76.1"),
    Dependency("Zstd_jll"; compat="1.5.7"),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"7")
