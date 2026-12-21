# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder
name = "ImageMagick"
upstream_version = v"7.1.2-38"
version = VersionNumber(
    upstream_version.major,
    upstream_version.minor,
    upstream_version.patch * 1000 + upstream_version.prerelease[1] + 2
)

# Collection of sources required to build imagemagick
sources = [
    GitSource("https://github.com/ImageMagick/ImageMagick",
              "66f4398441a0cdc08324962a98b0c472f7df0cee"; tag="$(upstream_version)"),
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/ImageMagick*/

atomic_patch -p1 ../patches/urlmon.patch

export LDFLAGS="${LDFLAGS} -L${libdir}"

./configure --prefix=${prefix} \
    --build=${MACHTYPE} \
    --host=${target} \
    --without-x \
    --disable-openmp \
    --disable-installed \
    --disable-dependency-tracking \
    --without-frozenpaths \
    --without-perl \
    --disable-docs \
    --disable-static \
    --with-gslib
make -j${nproc}
make install
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = expand_cxxstring_abis(supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct(["libMagickWand", "libMagickWand-7.Q16HDRI"], :libwand),
    ExecutableProduct("convert", :imagemagick_convert),
    ExecutableProduct("identify", :identify),
    ExecutableProduct("magick", :magick),
    ExecutableProduct("montage", :montage),
    ExecutableProduct("mogrify", :mogrify),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("Ghostscript_jll"; compat="10.8.0"),
    Dependency("Libtiff_jll"; compat="4.7.3"),
    Dependency("OpenJpeg_jll"; compat="2.5.5"),
    Dependency("JpegTurbo_jll"; compat="3.2.1"),
    Dependency("Zlib_jll"; compat="1.2.12"),
    Dependency("FFTW_jll"; compat="3.3.12"),
    Dependency("libpng_jll"; compat="1.6.59"),
    Dependency("libwebp_jll"; compat="1.6.1"),
    Dependency("libzip_jll"; compat="1.12.1"),
    Dependency("Bzip2_jll"; compat="1.0.9"),
    Dependency("Zstd_jll"; compat="1.6.0"),
#    Dependency("Fontconfig_jll"),
#    Dependency("FreeType2_jll"),
#    Dependency("Pango_jll"),
#    Dependency("Librsvg_jll"),
]

# Build the tarballs, and possibly a `build.jl` as well.
# Using GCC 6 to get a newer libc, required by OpenJpeg that is pulled in by Libtiff
# Using GCC 11: libLerc (from LERC_jll, pulled in by Libtiff) needs libstdc++ symbols at GLIBCXX_3.4.29
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               clang_use_lld=false, julia_compat="1.10", preferred_gcc_version=v"11")
