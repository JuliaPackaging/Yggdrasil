# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "libcrystfel"
version = v"0.13.0"

# Collection of sources required to complete build
sources = [
    GitSource("https://gitlab.desy.de/thomas.white/crystfel.git", "23275765c58eec22aa027878870f747188768600"; tag="$(version)"),
    GitSource("https://gitlab.desy.de/thomas.white/fdip.git", "631792e90ed2c3e226dce77bf97917305293ac66"),
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/crystfel
mv ../fdip subprojects/fdip
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/programs-option.patch

# --wrap-mode: Don't download other sources automatically
# -std=c++14:  fdip forces C++11 but we need C++14 for Eigen 5 so we override it here.
# -Dprograms=false: The programs would link against whichever MPI variant of
#                   HDF5_jll is installed, which fails where that MPI is missing.
meson setup \
      --cross-file=${MESON_TARGET_TOOLCHAIN} \
      --buildtype=release \
      --wrap-mode=nodownload \
      -Dcpp_args="-std=c++14" \
      -Dprograms=false \
      build

meson compile -C build
meson install -C build

install_license COPYING
"""

# fmemopen() needs macOS 10.13
sources, script = require_macos_sdk("10.13", sources, script)

platforms = supported_platforms()
# Windows is not supported because we need forkpty() (and probably other
# things).
filter!(!Sys.iswindows, platforms)
platforms = expand_cxxstring_abis(platforms)

# The products that we will ensure are always built
products = [
    FileProduct("include/crystfel/reflist.h", :reflist_h),
    FileProduct("include/crystfel/symmetry.h", :symmetry_h),
    FileProduct("include/crystfel/cell.h", :cell_h),
    FileProduct("include/crystfel/reflist-utils.h", :reflist_utils_h),
    FileProduct("include/crystfel/thread-pool.h", :thread_pool_h),
    FileProduct("include/crystfel/utils.h", :utils_h),
    FileProduct("include/crystfel/geometry.h", :geometry_h),
    FileProduct("include/crystfel/peaks.h", :peaks_h),
    FileProduct("include/crystfel/stream.h", :stream_h),
    FileProduct("include/crystfel/index.h", :index_h),
    FileProduct("include/crystfel/image.h", :image_h),
    FileProduct("include/crystfel/filters.h", :filters_h),
    FileProduct("include/crystfel/cell-utils.h", :cell_utils_h),
    FileProduct("include/crystfel/integer_matrix.h", :integer_matrix_h),
    FileProduct("include/crystfel/crystal.h", :crystal_h),
    FileProduct("include/crystfel/predict-refine.h", :predict_refine_h),
    FileProduct("include/crystfel/integration.h", :integration_h),
    FileProduct("include/crystfel/rational.h", :rational_h),
    FileProduct("include/crystfel/spectrum.h", :spectrum_h),
    FileProduct("include/crystfel/datatemplate.h", :datatemplate_h),
    FileProduct("include/crystfel/colscale.h", :colscale_h),
    FileProduct("include/crystfel/detgeom.h", :detgeom_h),
    FileProduct("include/crystfel/fom.h", :fom_h),
    FileProduct("include/crystfel/crystfel-mille.h", :crystfel_mille_h),
    LibraryProduct("libcrystfel", :libcrystfel)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    # Eigen is required for fdip. It's a header-only library so we can get away
    # with it only being a build dependency.
    BuildDependency("Eigen_jll"),
    Dependency("HDF5_jll"; compat="~2.3"),
    # HDF5_jll is only published as MPI variants and its headers include
    # `mpi.h`. libcrystfel never calls MPI, so it only needs the header.
    BuildDependency("MPICH_jll"),
    Dependency("GSL_jll"; compat="~2.8.1"),
    Dependency("FFTW_jll"; compat="3.3.10"),
    Dependency("Libtiff_jll"; compat="4.7.2"),
    Dependency("msgpack_jll"; compat="6.0.1"),
    Dependency("Zlib_jll"; compat="1.2.12"),
    # glibc has argp built in
    BuildDependency("argp_standalone_jll"; platforms=filter(p -> libc(p) != "glibc", platforms)),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10",
               # GCC version required by HDF5
               preferred_gcc_version=v"12")
