using BinaryBuilder2

include("../../GCC/common.jl")

name = "GFortran"
version = v"14.4.0"

# The sources and patches (symlinked from `G/GCC/GCC@14`) are those of GCC v14.4.0;
# `GFortran_jll` is installed with its `GCC_link_tools_jll`
sources = [
    ArchiveSource(gcc_release_urls(version),
                  "752b6f567beac83159c77a7680b1316bdd784738bff9a9d070112c09da90f6d9"),
    ArchiveSource(gnu_urls("mpfr/mpfr-4.1.0.tar.xz"),
                  "0c98a3f1732ff6ca4ea690552079da9c597872d30e96ec28414ee23c95558a7f";
                  target="gcc-$(version)"),
    ArchiveSource(gnu_urls("mpc/mpc-1.2.1.tar.gz"),
                  "17503d2c395dfcf106b622dc142683c1199431d095367c6aacba6eec30340459";
                  target="gcc-$(version)"),
    ArchiveSource(gcc_infrastructure_urls("isl-0.24.tar.bz2"),
                  "fcf78dd9656c10eb8cf9fbd5f59a0b6b01386205fe1934b3b287a0a1898145c0";
                  target="gcc-$(version)"),
    ArchiveSource(gnu_urls("gmp/gmp-6.2.1.tar.xz"),
                  "fd4829912cddd12f84181c3451cc752be224643e87fac497b69edddadc49b4f2";
                  target="gcc-$(version)"),
    DirectorySource("./bundled"; target="bundled", follow_symlinks=true),
]

script = gcc_script(; languages = ["c", "fortran"])
platforms = gcc_platforms()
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
