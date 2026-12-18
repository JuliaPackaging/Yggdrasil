# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder2

# `version` is the package version; its major and minor components select the upstream release.
# `widths` lists the code unit widths (8, 16, 32) whose libraries are built.
# `julia_compat` is the Julia compat bound of the package.
# BinaryBuilder2 reads the command-line arguments itself; `ARGS` is only kept so that the
# callers need not change.
function build_pcre2(ARGS, name::String, version::VersionNumber, widths::Vector{Int};
                     julia_compat::String="1.10")

    upstream_version = "$(version.major).$(version.minor)"

    # Collection of sources required to complete build
    sources = [
        # We use an archive because (a) the archives are signed, hence
        # presumably immutable, and (b) the git source uses submodules.
        ArchiveSource("https://github.com/PCRE2Project/pcre2/releases/download/pcre2-$(upstream_version)/pcre2-$(upstream_version).tar.bz2",
                      "7fab184d17d8f24f52deb4eb3782af7484541913cbc75295c5d292b1cf9e1a1d"),
    ]

    # Bash recipe for building across all platforms
    script = "WIDTHS=\"$(join(widths, ' '))\"\n" * raw"""
cd $WORKSPACE/srcdir/pcre2*

# Force optimization
export CFLAGS="${CFLAGS:-} -O3"

config_flags=()
for width in 8 16 32; do
    if [[ " ${WIDTHS} " == *" ${width} "* ]]; then
        config_flags+=(--enable-pcre2-${width})
    else
        config_flags+=(--disable-pcre2-${width})
    fi
done

./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target} \
    --disable-symvers \
    --enable-jit \
    "${config_flags[@]}"

make -j${nproc}
make install

# On windows we also need libpcre2-${width}.dll
if [[ ${target} == *mingw* ]]; then
    for width in ${WIDTHS}; do
        ln -s libpcre2-${width}-0.dll ${bindir}/libpcre2-${width}.dll
    done
fi
"""

    # These are the platforms we will build for by default, unless further
    # platforms are passed in on the command line.
    # BinaryBuilder2's clang comes with the msan runtime.
    platforms = supported_platforms()
    push!(platforms, Platform("x86_64", "linux"; sanitize="memory"))

    # The products that we will ensure are always built
    products = [LibraryProduct("libpcre2-$(width)", Symbol("libpcre2_$(width)")) for width in widths]

    build_tarballs(;
        src_name = name,
        src_version = version,
        sources,
        script,
        platforms,
        products,
        julia_compat,
    )
end
