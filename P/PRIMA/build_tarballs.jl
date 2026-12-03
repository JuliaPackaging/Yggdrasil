# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "PRIMA"
version = v"0.7.1"
ygg_version = v"0.7.2"  # Julia compat for the GCC 14 runtime, with the v0.7.1 C ABI.

# Collection of sources required to complete build
sources = [
    GitSource("https://github.com/libprima/prima.git", "af58422ee307f6401a560454c696f229ae8e9bdf"; tag="v$(version)")
]

# Bash recipe for building across all platforms
script = raw"""
cd prima
cmake -S . -B build \
    -DCMAKE_INSTALL_PREFIX=$prefix \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_Fortran_FLAGS="${FFLAGS}"
cmake --build build --target install
install_license LICENCE.txt

"${CC}" -x c -Werror=incompatible-pointer-types -fsyntax-only -I"${includedir}" - <<'EOF'
#include <prima/prima.h>

typedef void (*objective)(const double *, double *);

void check_bobyqa(void)
{
    int (*bobyqa)(objective, int, double *, double *, const double *, const double *,
                  int *, double, double, double, int, int, int) = &prima_bobyqa;
    (void)bobyqa;
}
EOF
"""

heap_script = raw"""
FFLAGS="${FFLAGS:+${FFLAGS} }-ftrampoline-impl=heap"
""" * script * raw"""
for library in libprimac libprimaf; do
    headers=$("${target}-readelf" -W -l "${libdir}/${library}.${dlext}")
    grep -E 'GNU_STACK.* RW +0x' <<< "${headers}"
done
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()
platforms = expand_gfortran_versions(platforms)
platforms = filter(p -> libgfortran_version(p) != v"3", platforms)

# gfortran uses stack trampolines for nested procedure callbacks. Heap trampolines
# keep those callbacks usable on glibc systems that reject executable stacks.
heap_trampolines(p) = Sys.islinux(p) && libc(p) == "glibc" && arch(p) in ("x86_64", "aarch64") &&
                      libgfortran_version(p) == v"5"
platforms_heap, platforms_other = filter(heap_trampolines, platforms), filter(!heap_trampolines, platforms)

# The products that we will ensure are always built
products = [
    LibraryProduct("libprimac", :libprimac),
    LibraryProduct("libprimaf", :libprimaf)
]

# Dependencies that must be installed before this package can be built
dependencies = [
    # libgcc_s supplies the heap trampoline helpers starting with GCC 14.
    Dependency("CompilerSupportLibraries_jll"; compat="1.3.0"),
]

# BinaryBuilder uses the triplets in ARGS when a platform list is supplied.
function build_prima(args, build_script, platforms, select_target; kwargs...)
    args = copy(args)
    target_arg = findfirst(arg -> !startswith(arg, "--"), args)
    if target_arg !== nothing
        targets = filter(select_target, split(args[target_arg], ','))
        isempty(targets) && return
        args[target_arg] = join(targets, ',')
    end
    return build_tarballs(args, name, ygg_version, sources, build_script, platforms, products, dependencies;
                          julia_compat="1.12", kwargs...)
end

heap_target(target) = any(p -> platforms_match(triplet(p), target), platforms_heap)
if "--help" in ARGS
    build_prima(["--help"], script, platforms_other, !heap_target)
else
    build_prima(ARGS, heap_script, platforms_heap, heap_target; preferred_gcc_version=v"14")
    build_prima(ARGS, script, platforms_other, !heap_target)
end
