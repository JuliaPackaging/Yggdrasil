using BinaryBuilder

name = "Glib"
# Odd minor versions are development versions; skip them
version = v"2.90.3"

# Collection of sources required to build Glib
sources = [
    ArchiveSource("https://ftp.gnome.org/pub/gnome/sources/glib/$(version.major).$(version.minor)/glib-$(version).tar.xz",
                  "03210c169b2e5f122fd7e12070c7423f4fbf9139cecdeb9c6a11ef4d46773574"),
    DirectorySource("bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/glib-*
install_license COPYING

# meson shouldn't be so opinionated (mesonbuild/meson#4542 is incomplete)
sed -i '/Werror=unused-command-line-argument/d' /usr/lib/python3.9/site-packages/mesonbuild/compilers/mixins/clang.py

# tell meson about the target system
if [[ "${target}" == *-darwin* ]]; then
    sed -i "/^\[host_machine\]/a subsystem = 'macos'" "$MESON_TARGET_TOOLCHAIN"
fi

if [[ "${target}" == *-freebsd* ]]; then
    # Adapt patch relative to `xattr` from
    # http://cvsweb.netbsd.org/bsdweb.cgi/pkgsrc/devel/glib2/patches/patch-meson.build?rev=1.2&content-type=text/x-cvsweb-markup.
    # Quoting the comment:
    #     Don't fail if getxattr is not available. The code is already ready
    #     for this case with some small configure changes.
    atomic_patch -p1 ../patches/freebsd-have_xattr.patch
fi

if [[ "${target}" == *-mingw32* ]]; then
    # gwin32packageparser.c needs windows.applicationmodel.core.h (WinRT/UWP
    # headers), which this mingw-w64 toolchain shard lacks. It's only used for
    # UWP package-identity enumeration (gwin32appinfo.c's uwp_package_cb call),
    # not core GLib functionality, so stub it out when the header is missing
    # rather than failing the whole build.
    cp ../files/gwin32packageparser.c gio/gwin32packageparser.c
fi

mkdir build_glib && cd build_glib

MESON_FLAGS=(--cross-file="${MESON_TARGET_TOOLCHAIN}")
MESON_FLAGS+=(--buildtype=release)
MESON_FLAGS+=(-Dman=false)
MESON_FLAGS+=(-Dtests=false)

if [[ "${target}" == *-freebsd* ]]; then
    # Our FreeBSD libc has `environ` as undefined symbol, so the linker will
    # complain if this symbol is used in the built library, even if this won't
    # be a problem at runtime. This flag allows having undefined symbols.
    MESON_FLAGS+=(-Db_lundef=false)
fi

if [[ "${target}" != *-mingw* ]]; then
    # on Windows, we can't build both static and shared libraries at the same time,
    # so stick to the shared one until we have a need for a static build
    MESON_FLAGS+=(--default-library both)
fi

meson "${MESON_FLAGS[@]}" ..

# Meson beautifully forces thin archives, without checking whether the dynamic linker
# actually supports them: <https://github.com/mesonbuild/meson/issues/10823>.  Let's remove
# the (deprecated...) `T` option to `ar`
sed -i.bak 's/csrDT/csrD/' build.ninja

ninja -j${nproc} --verbose
ninja install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
# The JLL opens these in this order. Keep each library after the ones it links to, so that
# an older system GLib in LD_LIBRARY_PATH is not picked up instead.
products = [
    LibraryProduct(["libglib-2", "libglib-2.0"], :libglib),
    LibraryProduct(["libgmodule-2", "libgmodule-2.0"], :libgmodule),
    LibraryProduct(["libgobject-2", "libgobject-2.0"], :libgobject),
    LibraryProduct(["libgthread-2", "libgthread-2.0"], :libgthread),
    LibraryProduct(["libgio-2", "libgio-2.0"], :libgio),
    LibraryProduct(["libgirepository-2", "libgirepository-2.0"], :libgirepository),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    # Host gettext needed for "msgfmt"
    HostBuildDependency("Gettext_jll"),
    Dependency("GettextRuntime_jll"; compat="0.22.4"),
    Dependency("Libffi_jll"; compat="~3.4.7"),
    Dependency("Libiconv_jll"),
    Dependency("Libmount_jll"; platforms=filter(Sys.islinux, platforms)),
    Dependency("PCRE2_jll"; compat="10.42.0"),
    Dependency("Zlib_jll"; compat="1.2.12"),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               clang_use_lld=false, julia_compat="1.10", preferred_gcc_version=v"6")
