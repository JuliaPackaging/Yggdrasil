using BinaryBuilder, Pkg

name = "Notcurses"
version = v"3.0.18"
sources = [
    GitSource("https://github.com/dankamongmen/notcurses",
              "9a508f418cd4f45327acb8e2a5fdc4708476f24b";
              tag="v$(version)"),
    DirectorySource("bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/notcurses*
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/repent.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/0001-also-look-for-shared-libraries-on-Windows.patch

if [[ $target == *mingw* ]]; then
    export CFLAGS="${CFLAGS} -D_WIN32_WINNT=0x0600"
    cp ${WORKSPACE}/srcdir/headers/pthread_time.h /opt/${target}/${target}/sys-root/include/pthread_time.h
fi

multimedia=ffmpeg
if [[ ${target} == *mingw* ]]; then
    # FFMpeg is not found (why?)
    # We patch CMakelists.txt for shared libraries in Windows, maybe this goes wrong?
    multimedia=none
fi

FLAGS=(
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN}
    -DCMAKE_INSTALL_PREFIX=${prefix}
    -DCMAKE_BUILD_TYPE=Release
    -DBUILD_EXECUTABLES=ON
    -DBUILD_SHARED_LIBS=ON
    -DUSE_CXX=OFF
    -DUSE_DOCTEST=OFF
    -DUSE_MULTIMEDIA=${multimedia}
    -DUSE_PANDOC=OFF
    -DUSE_POC=OFF
    -DUSE_QRCODEGEN=OFF
    -DUSE_STATIC=OFF
)

if [[ ${target} == x86_64-linux-musl ]]; then
    # Remove some host files that confuse the build system
    rm /usr/lib/libncurses*
    rm /usr/lib/libexpat.*
fi

if [[ ${target} == *mingw* ]]; then
    # Allow multiple definitions of symbols. This is needed as
    # band-aid because many our dependencies (at least libexpat,
    # libharfbuzz, libintl, libunistring) re-export multi-byte string
    # functions (`mbrtowc` and friends) that are defined in a system
    # library. We could fix all these libraries (see `Ncurses` for a
    # fix), but this is easier.
    FLAGS+=(
        -DCMAKE_SHARED_LINKER_FLAGS="-Wl,--allow-multiple-definition"
    )
fi

cmake -B build "${FLAGS[@]}"
cmake --build build --parallel ${nproc}
cmake --install build
install_license COPYRIGHT
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line.
platforms = supported_platforms()

# The products that we will ensure are always built.
products = [
    ExecutableProduct("notcurses-demo", :notcurses_demo),
    ExecutableProduct("notcurses-info", :notcurses_info),
    LibraryProduct("libnotcurses", :libnotcurses),
    LibraryProduct("libnotcurses-core", :libnotcurses_core),
    LibraryProduct("libnotcurses-ffi", :libnotcurses_ffi),
]

# Dependencies that must be installed before this package can be built.
llvm_version = v"13.0.1+1"
dependencies = [
    Dependency("FFMPEG_jll"; compat="9.1.0"),
    Dependency("Ncurses_jll"; compat="6.6"),
    Dependency("libdeflate_jll"; compat="1.25"),
    Dependency("libunistring_jll"; compat="1.4.1"),
]

# GCC 12 to match FFMPEG_jll and x265_jll: linking against libx265 needs the
# newer libstdc++ (GLIBCXX_3.4.29).
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"12", preferred_llvm_version=llvm_version)
