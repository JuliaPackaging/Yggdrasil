# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "SoftFloat"
# Upstream release 3e
version = v"3.5.0"

sources = [
    # Upstream has no tags
    GitSource("https://github.com/ucb-bar/berkeley-softfloat-3.git",
              "f74b1e48110ac3a27dd49b787d164e55e42d81d1"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/berkeley-softfloat-3

# The by-value f128/extF80 functions only exist with SOFTFLOAT_FAST_INT64; the
# pointer-based ones (f128M_*, extF80M_*) are built by both templates.
if [[ ${nbits} == 64 ]]; then
    template=template-FAST_INT64
    fast_int64=-DSOFTFLOAT_FAST_INT64
else
    template=template-not-FAST_INT64
    fast_int64=
fi

# The templates' platform.h defines THREAD_LOCAL as _Thread_local, so the
# rounding mode and the exception flags are per thread
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/templates.patch
cp -rv build/${template} build/BinaryBuilder
cd build/BinaryBuilder

# 8086-SSE everywhere, so NaN results and invalid integer conversions do not
# depend on the platform
make -j${nproc} SPECIALIZE_TYPE=8086-SSE \
    COMPILE_C="${CC} -c ${fast_int64} \$(SOFTFLOAT_OPTS) \$(C_INCLUDES) -O2 -fPIC -o \$@"

# Accessors for the thread-local state, see bundled/sfjl.c
${CC} -c ${fast_int64} -I. -I../../source/include -O2 -fPIC -o sfjl.o ${WORKSPACE}/srcdir/sfjl.c

# Upstream builds only a static archive
mkdir -pv ${libdir}
${CC} -shared -o ${libdir}/libsoftfloat.${dlext} *.o

# softfloat.h must see the same SOFTFLOAT_FAST_INT64 and THREAD_LOCAL as the
# build, so the installed copy defines them itself
{
    echo "#define THREAD_LOCAL _Thread_local"
    if [[ -n "${fast_int64}" ]]; then
        echo "#define SOFTFLOAT_FAST_INT64"
    fi
    cat ../../source/include/softfloat.h
} > softfloat.h
install -Dvm 644 softfloat.h ${includedir}/softfloat.h
install -Dvm 644 ../../source/include/softfloat_types.h ${includedir}/softfloat_types.h

install_license ../../COPYING.txt
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libsoftfloat", :libsoftfloat),
]

dependencies = Dependency[]

# GCC 4.8 does not know _Thread_local
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"5")
