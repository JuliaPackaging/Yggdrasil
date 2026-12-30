using BinaryBuilder2

include("../common_bb2.jl")

# CompilerSupportLibraries for Julia 1.12 with GCC 15's runtime libraries
build_csl_bb2(v"1.4.1";
    gcc_major = p -> 15,
    unix_staticlibs = false,
    julia_compat = "1.12",
)
