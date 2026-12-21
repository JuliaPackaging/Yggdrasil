# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms
include(joinpath(@__DIR__, "..", "..", "platforms", "mpi.jl"))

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
export PKG_CONFIG_PATH="${libdir}/pkgconfig:${PKG_CONFIG_PATH}"
export GSL_LIBS="-L${libdir} -lgsl -lgslcblas -lm"
export HDF5_LIBS="-L${libdir} -lhdf5 -lhdf5_hl"
# LAL's HDF5 probe temporarily sets CC to h5cc's compiler, which is mpicc.
# Pin MPItrampoline's backend now so its mpicc wrapper cannot invoke itself.
export MPITRAMPOLINE_CC="${CC}"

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
# HDF5_jll is built for several MPI variants, so LAL must carry the same MPI
# platform tag and runtime dependencies even though its API is not MPI-based
# (as N/NetCDF does).
platforms, platform_dependencies = MPI.augment_platforms(platforms)

augment_platform_block = """
    using Base.BinaryPlatforms
    $(MPI.augment)
    augment_platform!(platform::Platform) = augment_mpi!(platform)
"""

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
]
append!(dependencies, platform_dependencies)

# Prevent MPItrampoline from resolving a system MPI implementation while the
# BinaryBuilder auditor validates each produced shared library.
ENV["MPITRAMPOLINE_DELAY_INIT"] = "1"

build_tarballs(
    ARGS,
    name,
    version,
    sources,
    script,
    platforms,
    products,
    dependencies;
    augment_platform_block,
    julia_compat="1.10",
    # We need at least GCC 8 to lock into the libgfortran5 Fortran ABI that
    # HDF5_jll 2.x and the MPI JLLs ship (as N/NetCDF does).
    preferred_gcc_version=v"8",
)
