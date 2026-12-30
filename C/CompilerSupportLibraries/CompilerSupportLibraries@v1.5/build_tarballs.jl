using BinaryBuilder2

include("../common_bb2.jl")

# CompilerSupportLibraries for Julia 1.13 and later: GCC 15's runtime libraries, with the
# static libraries and CRT objects that Julia links pkgimages with
build_csl_bb2(v"1.5.9";
    gcc_major = p -> 15,
    unix_staticlibs = true,
    julia_compat = "1.12",
)
