using BinaryBuilder2

include("../common.jl")

name = "GCC"
version = v"9.5.0"

# GMP, MPFR and MPC are the versions GCC 14 uses (GCC 9 accepts them, and their
# `config.sub` knows all of our hosts); ISL is the version from GCC 9's
# `contrib/download_prerequisites`, as newer ISL releases changed APIs that GCC 9 uses.
sources = [
    ArchiveSource(gcc_release_urls(version),
                  "27769f64ef1d4cd5e2be8682c0c93f9887983e6cfd1a927ce5a0a2915a95cf8f"),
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

# GCC has no aarch64-darwin port before GCC 12
platforms = gcc_platforms(filter(p -> !(Sys.isapple(p) && arch(p) == "aarch64"), supported_platforms()))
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

# Build trigger: 1
