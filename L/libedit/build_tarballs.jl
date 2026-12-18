# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message
using BinaryBuilder, Pkg

name = "libedit"
# Upstream names releases by the date of the NetBSD snapshot and the libedit version
version_string = "20260512-3.1"
snapshot, upstream_version = split(version_string, '-')
version = VersionNumber("$(upstream_version).$(snapshot)")

sources = [
    ArchiveSource("https://thrysoee.dk/editline/libedit-$(version_string).tar.gz",
                  "432d5e7ea8b0116dd39f2eca7bc11d0eed77faa6b77ea526ace89907c23ea4a0"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/libedit-*/
# Ncurses_jll has its headers in a subdirectory, and they include each other from above it
export CPPFLAGS="-I${includedir} -I${includedir}/ncursesw"
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} \
    --disable-static \
    --disable-examples
make -j${nproc}
make install
install_license COPYING
"""

platforms = supported_platforms()
# libedit needs termios
filter!(!Sys.iswindows, platforms)

products = [
    LibraryProduct("libedit", :libedit),
]

dependencies = [
    # The first version built for all of these platforms
    Dependency("Ncurses_jll"; compat="6.5.1"),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")
