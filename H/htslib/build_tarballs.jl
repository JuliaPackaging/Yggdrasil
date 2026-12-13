# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "htslib"
version_string = "1.22.2"
version = VersionNumber(version_string)

# Collection of sources required to complete build
sources = [
    ArchiveSource("https://github.com/samtools/htslib/releases/download/$(version_string)/htslib-$(version_string).tar.bz2",
                  "e4292a92f5995a0858ba17ae04708cbc2ff2e6ca3bdfc23b5d71b4f327164b6a"),
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir/htslib-*
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/ssse3-link-check.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/neon-interleaved-store.patch
./configure --prefix=${prefix} --build=${MACHTYPE} --host=${target}
make -j${nproc}
make install

# Delete static library
rm "${prefix}/lib/libhts.a"

# On Windows, product files are renamed so that BB can find them.
if [[ ${target} == *-mingw32 ]]; then
    # Add .exe extension to executables.
    for exefile in bgzip tabix htsfile; do
        mv "${bindir}/${exefile}" "${bindir}/${exefile}${exeext}"
    done
fi
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
# NOTE: Configuring i686-w64-mingw32 fails due to 'unable to find the recv()
# function' error. So we skip it for now.
platforms = supported_platforms(; exclude=Sys.iswindows)

# The products that we will ensure are always built
products = [
    LibraryProduct(["libhts", "hts"], :libhts),
    ExecutableProduct("bgzip", :bgzip),
    ExecutableProduct("tabix", :tabix),
    ExecutableProduct("htsfile", :htsfile),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    Dependency("Zlib_jll"),
    # Build against releases that provide RISC-V artifacts.
    Dependency("Bzip2_jll"; compat="1.0.9"),
    Dependency("XZ_jll"; compat="5.6.4"),
    Dependency("LibCURL_jll"; compat="7.73,8"),
    Dependency("OpenSSL_jll"; compat="3.0.16"),
    # The oldest compatible LibCURL links to LibSSH2, but resolves to a release without a RISC-V artifact.
    BuildDependency(PackageSpec(; name="LibSSH2_jll", version=v"1.11.3+1");
                    platforms=[Platform("riscv64", "linux")]),
]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", preferred_gcc_version=v"6")
