using BinaryBuilder, BinaryBuilderBase, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))

name = "Vim"
version_string = "9.2.0847"
version = VersionNumber(version_string)

sources = [
    GitSource("https://github.com/vim/vim.git",
              "581a2f3ac9c6f96a26324f6b2c8c11415fd0d452"; tag="v$(version_string)"),
    DirectorySource("bundled"),
]

# Bash recipe for building Vim
script = raw"""
cd $WORKSPACE/srcdir/vim*/

if [[ "${target}" == *-mingw* ]]; then
    atomic_patch -p0 ../patches/windows_build.patch
fi

# Set environment variables to help configure script during cross-compilation
export vim_cv_toupper_broken=no
export vim_cv_terminfo=yes
export vim_cv_tty_group=tty
export vim_cv_getcwd_broken=no
export vim_cv_stat_ignores_slash=yes
export vim_cv_tgetent=zero
export vim_cv_timer_create=no
export vim_cv_memmove_handles_overlap=yes

./configure \
    --prefix=${prefix} \
    --build=${MACHTYPE} \
    --host=${target} \
    --with-features=huge \
    --enable-multibyte \
    --enable-terminal \
    --with-tlib=ncursesw \
    --enable-gui=no \
    --without-x \
    --disable-netbeans

# Build and install
if [[ "${target}" == *-mingw* ]]; then
   cd src 
   # xxd's makefile does not inherit Vim's C standard; GCC 4 defaults to GNU89.
   make -C xxd -f Make_ming.mak CC="${CC} -std=gnu99"
   make -j${nproc} -f Make_ming.mak
   cp *.exe ${bindir}
   cd ..
else
   make -j${nproc}
   make install
fi
"""

# Platforms to build for
platforms = filter!(p -> !Sys.iswindows(p), supported_platforms())
platforms_windows = filter!(p -> Sys.iswindows(p), supported_platforms())

# Products to be built
products = [
    ExecutableProduct("vim", :vim),
]
products_windows = [
    ExecutableProduct("gvim", :gvim),
]

# Dependencies
dependencies = [
    HostBuildDependency("Gettext_jll"),
    # Build against the 6.6.0 artifacts: 6.6.2 needs libc symbols absent from older toolchain shards.
    Dependency("Ncurses_jll"; compat="6.6"),
    Dependency("Libiconv_jll"),
]

# Build the tarballs
if any(should_build_platform.(triplet.(platforms_windows)))
    build_tarballs(ARGS, name, version, sources, script, platforms_windows, products_windows, dependencies; julia_compat="1.6")
end

if any(should_build_platform.(triplet.(platforms)))
    build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.6")
end
