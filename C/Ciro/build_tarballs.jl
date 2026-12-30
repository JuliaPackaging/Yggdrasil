using BinaryBuilder, Pkg

name = "Ciro"
# Ciro_jll is versioned independently from the Ciro.jl package; the major
# tracks the native ABI (first public ABI = 1).
version = v"1.0.0"

sources = [
    GitSource("https://github.com/AbrJA/Ciro.jl.git", "3185bfb39a506af4ee14c4cafd1c2d9192c6fac5"; tag="libciro-v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/Ciro.jl/lib
# Link liburing-ffi (the library Liburing_jll loads) so the runtime dependency resolves.
make install prefix=${prefix} DLEXT=${dlext} CC=${CC} \
    URING_CFLAGS="-I${includedir}" URING_LIBS="-L${libdir} -luring-ffi"
install_license ${WORKSPACE}/srcdir/Ciro.jl/LICENSE
"""

platforms = supported_platforms()
# io_uring is Linux-only; other platforms use the pure-Julia Sockets backend in Ciro.jl.
filter!(p -> Sys.islinux(p), platforms)

products = [
    LibraryProduct("libciro", :libciro),
]

dependencies = [
    # 2.8 is the oldest Liburing_jll release with artifacts for all Linux platforms.
    Dependency("Liburing_jll"; compat="2.8"),
]

# liburing headers require C11 <stdatomic.h>, missing in the default GCC 4.8.5.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"5")
