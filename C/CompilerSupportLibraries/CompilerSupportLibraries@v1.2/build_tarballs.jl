using BinaryBuilder2

include("../common_bb2.jl")

# CompilerSupportLibraries for Julia 1.12 with GCC 13's runtime libraries, also for
# libgfortran 3 and 4
build_csl_bb2(v"1.2.1";
    gcc_major = p -> 13,
    unix_staticlibs = false,
    julia_compat = "1.12",
    libgfortran_versions = [3, 4, 5],
)
