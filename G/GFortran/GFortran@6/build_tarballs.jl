using BinaryBuilder2

include("../../GCC/common.jl")

name = "GFortran"
version = v"6.5.0"

# The sources, patches (symlinked from `G/GCC/GCC@6`) and compiler flags are those of
# GCC v6.5.0; `GFortran_jll` is installed with its `GCC_link_tools_jll`.  GCC 6 accepts these
# newer prerequisites (the same as GCC 7's), which, unlike the ones in its
# `contrib/download_prerequisites`, know about our aarch64 and ppc64le hosts
sources = [
    ArchiveSource(gcc_release_urls(version),
                  "7ef1796ce497e89479183702635b14bb7a46b53249209a5e0f999bebf4740945"),
    ArchiveSource(gnu_urls("mpfr/mpfr-3.1.4.tar.xz"),
                  "761413b16d749c53e2bfd2b1dfaa3b027b0e793e404b90b5fbaeef60af6517f5";
                  target="gcc-$(version)"),
    ArchiveSource(gnu_urls("mpc/mpc-1.0.3.tar.gz"),
                  "617decc6ea09889fb08ede330917a00b16809b8db88c29c31bfbb49cbf88ecc3";
                  target="gcc-$(version)"),
    ArchiveSource(gcc_infrastructure_urls("isl-0.16.1.tar.bz2"),
                  "412538bb65c799ac98e17e8cfcdacbb257a57362acfaaff254b0fcae970126d2";
                  target="gcc-$(version)"),
    ArchiveSource(gnu_urls("gmp/gmp-6.1.0.tar.xz"),
                  "68dadacce515b0f8a54f510edf07c1b636492bcdb8e8d54c56eb216225d16989";
                  target="gcc-$(version)"),
    DirectorySource("./bundled"; target="bundled", follow_symlinks=true),
]

script = gcc_script(;
    preamble = raw"""
    # GCC 6 is C++98 code and is built with GCC 14, which defaults to C++17 and rejects
    # old-style C (implicit declarations, int/pointer conversions) in GCC's bundled libraries
    export CFLAGS="-O2 -fpermissive" CXXFLAGS="-O2 -std=gnu++98"
    export CFLAGS_FOR_BUILD="${CFLAGS}" CXXFLAGS_FOR_BUILD="${CXXFLAGS}"

    if [[ "${target}" == *-darwin* ]]; then
        # libcilkrts doesn't build for darwin in GCC 5 to 7
        export enable_libcilkrts=no
    fi
    """,
    languages = ["c", "fortran"],
)

# GCC 6 has no aarch64-darwin or RISC-V ports
gcc6_targets = filter(supported_platforms()) do p
    !(arch(p) == "aarch64" && Sys.isapple(p)) && arch(p) != "riscv64"
end
platforms = gcc_platforms(gcc6_targets)
products = gfortran_products

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    build_spec_generator = gcc_build_spec_generator,
    extract_spec_generator = gfortran_extract_spec_generator,
    duplicate_extraction_handling = :ignore_all,
    # Julia < 1.10 breaks ties between matching artifacts by triplet, so it can load a
    # `GFortran_jll` artifact built for a different target than the one requested.
    julia_compat = "1.10",
)
