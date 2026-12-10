using BinaryBuilder2

include("../common.jl")

name = "GCC"
version = v"7.5.0"

# GMP, MPFR and MPC are the versions GCC 9 uses, and ISL is the version from GCC 8's
# `contrib/download_prerequisites` (GCC 7 accepts all of them). The `config.sub`s of
# GCC 7's own prerequisite versions (GMP 6.1.0, ISL 0.16.1) predate riscv64.
sources = [
    ArchiveSource(gcc_release_urls(version),
                  "b81946e7f01f90528a1f7352ab08cc602b9ccc05d4e44da4bd501c5a189ee661"),
    ArchiveSource(gnu_urls("mpfr/mpfr-4.1.0.tar.xz"),
                  "0c98a3f1732ff6ca4ea690552079da9c597872d30e96ec28414ee23c95558a7f";
                  target="gcc-$(version)"),
    ArchiveSource(gnu_urls("mpc/mpc-1.2.1.tar.gz"),
                  "17503d2c395dfcf106b622dc142683c1199431d095367c6aacba6eec30340459";
                  target="gcc-$(version)"),
    ArchiveSource(gcc_infrastructure_urls("isl-0.18.tar.bz2"),
                  "6b8b0fd7f81d0a957beb3679c81bbb34ccc7568d5682844d8924424a0dadcb1b";
                  target="gcc-$(version)"),
    ArchiveSource(gnu_urls("gmp/gmp-6.2.1.tar.xz"),
                  "fd4829912cddd12f84181c3451cc752be224643e87fac497b69edddadc49b4f2";
                  target="gcc-$(version)"),
    DirectorySource("./bundled"; target="bundled", follow_symlinks=true),
]

# GCC 7 is written in C++98 and is built here by GCC 14, which defaults to C++17 (where
# e.g. `register` is an error) and turns several old C warnings into errors.
script = gcc_script(;
    preamble = raw"""
    export CFLAGS="-g -O2 -fpermissive"
    export CXXFLAGS="-g -O2 -std=gnu++98"
    export CFLAGS_FOR_BUILD="${CFLAGS}"
    export CXXFLAGS_FOR_BUILD="${CXXFLAGS}"
    """,
)

# GCC 7 has no aarch64-darwin port
platforms = gcc_platforms(filter(p -> !(arch(p) == "aarch64" && Sys.isapple(p)), supported_platforms()))
products = gcc_products

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    build_spec_generator = gcc_build_spec_generator,
    extract_spec_generator = gcc_extract_spec_generator,
    duplicate_extraction_handling = :ignore_all,
    # Julia < 1.10 breaks ties between matching artifacts by triplet, so it can load a
    # GCC_jll artifact built for the wrong target.
    julia_compat = "1.10",
)

# Build trigger: 1
