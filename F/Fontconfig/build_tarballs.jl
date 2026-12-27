# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder

name = "Fontconfig"
version = v"2.19.0"

# Collection of sources required to build FriBidi
sources = [
    ArchiveSource("https://gitlab.freedesktop.org/api/v4/projects/890/packages/generic/fontconfig/$(version)/fontconfig-$(version).tar.xz",
                  "726aa8ef573c08ae3a721ed537dea45070bd23f531b369a5b65034f4e3553227"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/fontconfig-*

if [[ "${target}" == "${MACHTYPE}" ]]; then
    # When building for the host platform, the system libexpat is picked up
    rm -f /usr/lib/libexpat.so*
fi

# Fontconfig requires meson >= 1.11.0. Install it into a private directory; see the Pango recipe.
python3 -m pip install --ignore-installed --target=/tmp/meson meson==1.11.2
export PYTHONPATH="/tmp/meson${PYTHONPATH:+:${PYTHONPATH}}"
export PATH="/tmp/meson/bin:${PATH}"

FLAGS=()
if [[ "${target}" == *-linux-* ]]; then
    FLAGS+=(-Dcache-dir="/var/cache/fontconfig")
elif [[ "${target}" == *-freebsd* ]]; then
    FLAGS+=(-Dcache-dir="/var/db/fontconfig")
fi

# The default font directories already cover everything we need. Do not
# look for additional ones, since this would probe the build environment.
#
# Do not fall back to the bundled subprojects (e.g. a stub `libintl`).
meson setup builddir \
    --cross-file="${MESON_TARGET_TOOLCHAIN}" \
    --buildtype=release \
    --wrap-mode=nofallback \
    -Dadditional-fonts-dirs=no \
    -Dcache-build=disabled \
    -Ddoc=disabled \
    -Dtests=disabled \
    -Dtools=enabled \
    -Dxml-backend=expat \
    "${FLAGS[@]}"
meson compile -C builddir -j${nproc}
meson install -C builddir

install_license COPYING
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = supported_platforms()

# The products that we will ensure are always built
products = [
    LibraryProduct("libfontconfig", :libfontconfig),
    ExecutableProduct("fc-cache", :fc_cache),
    ExecutableProduct("fc-cat", :fc_cat),
    ExecutableProduct("fc-conflist", :fc_conflist),
    ExecutableProduct("fc-genconf", :fc_genconf),
    ExecutableProduct("fc-list", :fc_list),
    ExecutableProduct("fc-match", :fc_match),
    ExecutableProduct("fc-pattern", :fc_pattern),
    ExecutableProduct("fc-query", :fc_query),
    ExecutableProduct("fc-scan", :fc_scan),
    ExecutableProduct("fc-validate", :fc_validate),
    FileProduct("etc/fonts/fonts.conf", :fonts_conf),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    HostBuildDependency("gperf_jll"),
    Dependency("FreeType2_jll"; compat="2.13.4"),
    Dependency("Bzip2_jll"; compat="1.0.9"),
    Dependency("Zlib_jll"; compat="1.2.12"),
    Dependency("Libuuid_jll"; compat="2.41.0"),
    Dependency("Expat_jll"; compat="2.6.5"),
]

# @giordano: "I know this looks funky, but it makes code in the JLL indented correctly"
init_block = """
get!(ENV, "FONTCONFIG_FILE", fonts_conf)
    get!(ENV, "FONTCONFIG_PATH", dirname(ENV["FONTCONFIG_FILE"]))
"""

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               clang_use_lld=false, init_block=init_block, julia_compat="1.6", preferred_gcc_version=v"6")
