using BinaryBuilder2

include("../common.jl")

# Julia 1.9 would select the `sanitize+memory` artifact on x86_64-linux-gnu
# (it picks the lexicographically last matching triplet), so require Julia 1.10.
build_pcre2(ARGS, "PCRE2", v"10.50.0", [8]; julia_compat="1.10")
