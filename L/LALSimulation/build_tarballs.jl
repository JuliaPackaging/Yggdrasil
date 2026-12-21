# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms
include(joinpath(@__DIR__, "..", "..", "platforms", "mpi.jl"))

name = "LALSimulation"
version = v"7.0.1"

# Upstream release tarball for tag lalsimulation-v7.0.1 (released with
# lal-v8.0.1), with a generated configure script and VCS header.  Yggdrasil CI's
# LibGit2 rejects git.ligo.org's certificate.
sources = [
    ArchiveSource(
        "https://software.igwn.org/lscsoft/source/lalsuite/lalsimulation-$(version).tar.xz",
        "d24fc718ed353ed2e637ee8d48f632161601ea4f2a706b5b48e87ba070cea936",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/lalsimulation-*

update_configure_scripts

mkdir build
cd build

export CPPFLAGS="${CPPFLAGS} -I${includedir}"
export LDFLAGS="${LDFLAGS} -L${libdir}"
export PKG_CONFIG_PATH="${libdir}/pkgconfig:${PKG_CONFIG_PATH}"
export GSL_LIBS="-L${libdir} -lgsl -lgslcblas -lm"
# liblalsupport links HDF5, which links MPI; keep MPItrampoline's wrapper from
# invoking itself during configure's link tests.
export MPITRAMPOLINE_CC="${CC}"

# The library does not use OpenMP in practice (no GOMP symbols even when
# configure detects -fopenmp), so disable it rather than pull in libgomp.
../configure \
    --prefix=${prefix} \
    --build=${MACHTYPE} \
    --host=${target} \
    --disable-static \
    --enable-shared \
    --disable-python \
    --disable-swig \
    --disable-doxygen \
    --disable-help2man \
    --disable-gcc-flags \
    --disable-openmp \
    --with-fallback-data-path=no

make -j${nproc} V=1 -C include
make -j${nproc} V=1 -C lib
make -j${nproc} V=1 -C lib install
make install-pkgconfigDATA

install_license ../COPYING

test -f ${includedir}/lal/LALSimulation.h
test -f ${includedir}/lal/LALSimInspiral.h
test -f ${libdir}/pkgconfig/lalsimulation.pc
test -f ${prefix}/share/lalsimulation/LALSimNeutronStarEOS_AP4.dat.gz
"""

# LAL_jll links HDF5_jll, which is built for several MPI variants, so every
# LALSimulation artifact carries the same MPI tag (as N/NetCDF does).
# LALSuite's upstream package explicitly excludes Windows.
platforms = filter(!Sys.iswindows, supported_platforms())
platforms, platform_dependencies = MPI.augment_platforms(platforms)

augment_platform_block = """
    using Base.BinaryPlatforms
    $(MPI.augment)
    augment_platform!(platform::Platform) = augment_mpi!(platform)
"""

products = [
    LibraryProduct("liblalsimulation", :liblalsimulation),
    FileProduct("include/lal/LALSimulation.h", :lalsimulation_header),
    FileProduct("share/lalsimulation", :lalsimulation_data),
]

dependencies = [
    Dependency("LAL_jll"; compat="8.0.1"),
    Dependency("GSL_jll"; compat="2.8.1"),
]
append!(dependencies, platform_dependencies)

# Built with --with-fallback-data-path=no, so LALSimulation finds its data files
# (neutron-star EOS tables etc.) only through LAL_DATA_PATH.  Add this
# artifact's data directory so XLALSimNeutronStarEOSByName works out of the box.
init_block = raw"""
    lalsimulation_data_dir = joinpath(artifact_dir, "share", "lalsimulation")
    data_path = get(ENV, "LAL_DATA_PATH", "")
    if !(lalsimulation_data_dir in split(data_path, ':'))
        ENV["LAL_DATA_PATH"] = isempty(data_path) ? lalsimulation_data_dir : string(data_path, ':', lalsimulation_data_dir)
    end
"""

# Keep MPItrampoline from looking for a system MPI while the auditor dlopens
# the libraries.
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
    init_block,
    julia_compat="1.10",
    # We need at least GCC 8 to lock into the libgfortran5 Fortran ABI that
    # HDF5_jll 2.x and the MPI JLLs ship (as N/NetCDF does).
    preferred_gcc_version=v"8",
)
