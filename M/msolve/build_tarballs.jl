# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "msolve"
upstream_version = v"0.12.0"

version_offset = v"0.0.0"
version = VersionNumber(upstream_version.major*100+version_offset.major,
                        upstream_version.minor*100+version_offset.minor,
                        upstream_version.patch*100+version_offset.patch)

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/algebraic-solving/msolve.git", "ee8e27aa2ce80b480860f7d1f416fc539603553d"; tag="v$(upstream_version)")
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/msolve/
./autogen.sh

# FreeBSD's compiler wrapper uses the `includedir` environment variable, which
# configure overwrites, so pass the include directory explicitly.
export CPPFLAGS="-I${includedir}"

# msolve v0.12 uses pthreads but neither checks for nor links them.
export CFLAGS="${CFLAGS:--g -O2} -pthread"
export LDFLAGS="${LDFLAGS:+$LDFLAGS }-pthread"

ac_cv_func_malloc_0_nonnull=yes \
ac_cv_func_realloc_0_nonnull=yes \
./configure \
    --with-gnu-ld \
    --prefix=${prefix} \
    --build=${MACHTYPE} \
    --host=${target}
make -j${nproc}
make install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
filter!(!Sys.iswindows, platforms)   # not POSIX
# msolve v0.12 uses `__int128` unconditionally, which 32-bit targets lack.
filter!(p -> nbits(p) == 64, platforms)

platforms = expand_microarchitectures(platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libmsolve", :libmsolve),
    LibraryProduct("libneogb", :libneogb),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("GMP_jll", v"6.2.1"),
    Dependency("FLINT_jll", compat = "~301.600.000"),
    Dependency("MPFR_jll", v"4.1.1"),
    Dependency("OpenBLAS32_jll", v"0.3.29"),

    # For OpenMP we use libomp from `LLVMOpenMP_jll` where we use LLVM as compiler (BSD
    # systems), and libgomp from `CompilerSupportLibraries_jll` everywhere else.
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll", uuid="e66e0078-7015-5450-92f7-15fbd957f2ae"); platforms=filter(!Sys.isbsd, platforms)),
    Dependency(PackageSpec(name="LLVMOpenMP_jll", uuid="1d63c593-3942-5779-bab2-d838dc0a180e"); platforms=filter(Sys.isbsd, platforms)),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
  julia_compat="1.6", preferred_gcc_version = v"8")
