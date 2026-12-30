using BinaryBuilder2

include("../common.jl")

name = "GCC"
version = v"11.5.0"

# GMP, MPFR and MPC are the versions GCC 12 to 15 use (GCC 11 accepts them, and their
# `config.sub` knows all of our hosts); ISL is the version from GCC 11's
# `contrib/download_prerequisites`.
sources = [
    ArchiveSource(gcc_release_urls(version),
                  "a6e21868ead545cf87f0c01f84276e4b5281d672098591c1c896241f09363478"),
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

script = gcc_script()
platforms = gcc_platforms()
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
    # Julia < 1.10 breaks ties between matching artifacts by triplet, so it can select
    # a `GCC_jll` artifact built for a different target.
    julia_compat = "1.10",
)
