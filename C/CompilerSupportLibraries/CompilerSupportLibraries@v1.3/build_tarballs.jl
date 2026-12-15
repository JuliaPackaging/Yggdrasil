using BinaryBuilder2

include("../common_bb2.jl")

# CompilerSupportLibraries for Julia 1.12: GCC 14's runtime libraries, except on aarch64 macOS.
# There, v1.3.2 and the v1.3.1 that Julia 1.12 bundles ship GCC 15's, as BinaryBuilder has
# no GCC 14 for it, so binaries built for it may need GCC 15's.
build_csl_bb2(v"1.3.3";
    gcc_major = p -> (Sys.isapple(p) && arch(p) == "aarch64") ? 15 : 14,
    unix_staticlibs = false,
    julia_compat = "1.12",
)
