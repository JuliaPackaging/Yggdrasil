# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.

# A package whose `build_tarballs.jl` starts with `using BinaryBuilder2` builds with
# BinaryBuilder2; the others build with BinaryBuilder.
if !@isdefined(BinaryBuilder2)
    using BinaryBuilder, Pkg
    using BinaryBuilderBase: sanitize
end

# `version` is the package version; its major and minor components select the upstream release.
# `widths` lists the code unit widths (8, 16, 32) whose libraries are built.
# `julia_compat` is the Julia compat bound of the package.
function build_pcre2(ARGS, name::String, version::VersionNumber, widths::Vector{Int};
                     julia_compat::String="1.9")

    upstream_version = "$(version.major).$(version.minor)"
    hashes = Dict(
        "10.49" => "53c156e1ba416a20da8e65395daa132da0d80e76910424caca3fcdae7831d384",
        "10.50" => "7fab184d17d8f24f52deb4eb3782af7484541913cbc75295c5d292b1cf9e1a1d",
    )

    # Collection of sources required to complete build
    sources = [
        # We use an archive because (a) the archives are signed, hence
        # presumably immutable, and (b) the git source uses submodules.
        ArchiveSource("https://github.com/PCRE2Project/pcre2/releases/download/pcre2-$(upstream_version)/pcre2-$(upstream_version).tar.bz2",
                      hashes[upstream_version]),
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
    # platforms are passed in on the command line
    platforms = supported_platforms()
    push!(platforms, Platform("x86_64", "linux"; sanitize="memory"))

    # The products that we will ensure are always built
    products = [LibraryProduct("libpcre2-$(width)", Symbol("libpcre2_$(width)")) for width in widths]

    if @isdefined(BinaryBuilder2)
        # BinaryBuilder2's clang comes with the msan runtime
        dependencies = []
        kwargs = (;)
    else
        # BinaryBuilder's clang lacks the msan runtime, so install it from LLVMCompilerRT_jll
        script = raw"""
if [[ ${bb_full_target} == *-sanitize+memory* ]]; then
    cp -rL ${libdir}/linux/* /opt/x86_64-linux-musl/lib/clang/*/lib/linux/
fi
""" * script
        llvm_version = v"13.0.1"
        dependencies = [
            BuildDependency(PackageSpec(name="LLVMCompilerRT_jll",
                                        uuid="4e17d02c-6bf5-513e-be62-445f41c75a11",
                                        version=string(llvm_version));
                            platforms=filter(p -> sanitize(p)=="memory", platforms)),
        ]
        # Need at least GCC 5 for asm instructions on i686
        # (We could instead patch the asm instructions.)
        kwargs = (; preferred_gcc_version=v"5", preferred_llvm_version=llvm_version)
    end

    build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
                   julia_compat, kwargs...)
end
