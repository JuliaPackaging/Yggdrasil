# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

name = "LAL"
version = v"8.0.1"

# Upstream release tarball for tag lal-v8.0.1, with a generated configure script
# and VCS header.  Yggdrasil CI's LibGit2 rejects git.ligo.org's certificate.
sources = [
    ArchiveSource(
        "https://software.igwn.org/lscsoft/source/lalsuite/lal-$(version).tar.xz",
        "3176b96d17fb1ddfabfe97f3ed56cbd2b65c538af42b679f0fb981667e11faee",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/lal-*

update_configure_scripts

mkdir build
cd build

export CPPFLAGS="${CPPFLAGS} -I${includedir}"
export LDFLAGS="${LDFLAGS} -L${libdir}"
export GSL_LIBS="-L${libdir} -lgsl -lgslcblas -lm"
export HDF5_LIBS="-L${libdir} -lhdf5 -lhdf5_hl"

../configure \
    --prefix=${prefix} \
    --build=${MACHTYPE} \
    --host=${target} \
    --disable-static \
    --enable-shared \
    --disable-python \
    --disable-swig \
    --disable-swig-python \
    --disable-swig-octave \
    --disable-doxygen \
    --disable-help2man \
    --disable-gcc-flags \
    --enable-pthread-lock \
    --with-fallback-data-path=no \
    --with-hdf5=yes

make -j${nproc} V=1 -C include
make -j${nproc} V=1 -C lib
make -j${nproc} V=1 -C lib install
make install-pkgconfigDATA

# pkg-config expands Zlib_jll's prefix while configuring, so remove those
# build-only paths from the installed metadata.
sed -i \
    -e "s|-L${libdir} ||g" \
    -e "s|-I${includedir} ||g" \
    ${libdir}/pkgconfig/lalsupport.pc

rm -v ${prefix}/share/man/man7/LAL_DEBUG_LEVEL.7

install_license ../COPYING

test -f ${includedir}/lal/LALDatatypes.h
test -f ${includedir}/lal/LALDict.h
test -f ${includedir}/lal/XLALError.h
test -f ${libdir}/pkgconfig/lal.pc
test -f ${libdir}/pkgconfig/lalsupport.pc
# --with-fallback-data-path=no must keep the build prefix out of the library.
# (A bare `! grep` cannot fail under `set -e`, so test explicitly.)
if grep -a -l -F "${prefix}/share/lal" ${libdir}/liblalsupport*; then
    echo "liblalsupport embeds the build prefix" >&2; exit 1
fi
"""

# LALSuite's upstream package explicitly excludes Windows.
platforms = filter(!Sys.iswindows, supported_platforms())

products = [
    LibraryProduct("liblal", :liblal),
    LibraryProduct("liblalsupport", :liblalsupport),
    FileProduct("include/lal", :lal_headers),
]

dependencies = [
    Dependency("FFTW_jll"; compat="3.3.11"),
    Dependency("GSL_jll"; compat="2.8.1"),
    Dependency("HDF5_jll"; compat="2.3.0"),
    Dependency("Zlib_jll"; compat="1.2.12"),
    # HDF5_jll is only published as MPI variants and its headers include
    # `mpi.h`. LAL never calls MPI, so it is built once per platform, works with
    # every HDF5_jll variant, and needs an MPI implementation only at build time
    # (as H/HDF5_plugins does).  Without an MPI tag, BinaryBuilder installs
    # HDF5_jll's OpenMPI variant, so use OpenMPI for configure's link tests.
    BuildDependency("OpenMPI_jll"),
]

build_tarballs(
    ARGS,
    name,
    version,
    sources,
    script,
    platforms,
    products,
    dependencies;
    julia_compat="1.10",
    # We need at least GCC 8 to lock into the libgfortran5 Fortran ABI that
    # HDF5_jll 2.x ships.
    preferred_gcc_version=v"8",
)
