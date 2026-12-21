using BinaryBuilder, Pkg

name = "libfabric"
version = v"2.7.0"

sources = [
    GitSource("https://github.com/ofiwg/libfabric", "9011331bb34bb90b38a7aad53857df4430c5db45"; tag="v$(version)"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/libfabric

atomic_patch -p1 ${WORKSPACE}/srcdir/patches/lpp-struct-iovec.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/o-tmpfile.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/musl-headers.patch

args=(--with-dlopen)
if [[ ${target} == *freebsd* ]]; then
    # verbs on FreeBSD requires the Linux kernel header files
    # (Maybe a cross-compiling bug?)
    args+=(--enable-verbs=no)
    # The lpp provider and the monitor hook need Linux kernel headers and
    # filesystem magic numbers, which configure does not check for
    args+=(--enable-lpp=no --enable-monitor=no)
fi

./autogen.sh
./configure --build=${MACHTYPE} --host=${target} --prefix=${prefix} ${args[@]}
make -j${nproc}
make install
"""

# libfabric only builds on Linux, OS X, and FreeBSD
platforms = supported_platforms()
filter!(!Sys.iswindows, platforms)

products = [
    LibraryProduct("libfabric", :libfabric),
]

dependencies = [
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll", uuid="e66e0078-7015-5450-92f7-15fbd957f2ae")),
]

# We need at least GCC 5 for `<stdatomic.h>`
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"5")
