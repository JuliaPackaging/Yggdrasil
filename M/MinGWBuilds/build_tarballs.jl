using BinaryBuilder
using Base.BinaryPlatforms: arch

name = "MinGWBuilds"
version = v"14.2.0"

# Upstream's prebuilt MinGW-W64-builds toolchains, repackaged unmodified rather than
# built from source: this JLL exists to ship exactly the toolchain that PackageCompiler.jl
# downloads as its `mingw-w64` artifact, so that PackageCompiler can move to it without
# any change to what users install.  The build fails unless each tarball's tree hash
# equals that artifact's `git-tree-sha1`.  GCCToolchain_jll is the toolchain built from
# source; this recipe can go once PackageCompiler no longer needs these exact binaries.
upstream_release = "$(version)-rt_v12-rev0"
archives = Dict(
    "x86_64" => (
        file = "x86_64-$(version)-release-posix-seh-msvcrt-rt_v12-rev0.7z",
        sha256 = "8afdb7e16253e3d235ea933cb40b2c14d0c9ba334aa668ab9e2eada472a0caef",
        git_tree_sha1 = "b17bda08a19173572926f43a48aad5ef3d845e7c",
    ),
    "i686" => (
        file = "i686-$(version)-release-posix-dwarf-msvcrt-rt_v12-rev0.7z",
        sha256 = "e5a4e3b11900bdd7bd1c3b6050e7ae0c6c9d5c12b19cd8e1cd444a99eb49359e",
        git_tree_sha1 = "85a99abd904b7d85813340fa459899f61fe2e9cc",
    ),
)

sources = [
    FileSource("https://github.com/niXman/mingw-builds-binaries/releases/download/$(upstream_release)/$(a.file)", a.sha256)
    for a in values(archives)
]

# `extracted_files/mingw{64,32}` is the layout of PackageCompiler.jl's artifact.  Nothing
# else may go into the prefix, so no `install_license`: the distribution carries its
# licenses in `mingw{64,32}/licenses`.
script = raw"""
cd ${WORKSPACE}/srcdir
case "${target}" in
    x86_64-w64-mingw32) archive=x86_64-*-release-posix-seh-msvcrt-*.7z ;;
    i686-w64-mingw32) archive=i686-*-release-posix-dwarf-msvcrt-*.7z ;;
    *) echo "Unsupported target: ${target}" >&2; exit 1 ;;
esac
mkdir -pv ${prefix}/extracted_files
7z x -bd -o${prefix}/extracted_files ${archive}
"""

# Upstream only publishes Windows binaries.
platforms = filter!(Sys.iswindows, supported_platforms())

products = [
    FileProduct(["extracted_files/mingw64/bin/gcc.exe", "extracted_files/mingw32/bin/gcc.exe"], :gcc_exe),
    FileProduct(["extracted_files/mingw64/bin/g++.exe", "extracted_files/mingw32/bin/g++.exe"], :gxx_exe),
]

dependencies = [
    HostBuildDependency("p7zip_jll"),
]

# The audit is skipped because it may modify the binaries and add files, which would
# change the tree hash.
# The artifacts are lazy, as PackageCompiler.jl's are: the toolchain is ~700 MB unpacked.
build_info = build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
                            julia_compat="1.6", lazy_artifacts=true, skip_audit=true)

for (platform, (_, _, git_hash, _)) in build_info
    expected = archives[arch(platform)].git_tree_sha1
    if string(git_hash) != expected
        error("Tree hash for $(triplet(platform)) is $(git_hash), but PackageCompiler.jl's `mingw-w64` artifact has $(expected)")
    end
end
