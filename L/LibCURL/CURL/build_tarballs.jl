include("../common.jl")

build_libcurl(ARGS, "CURL", v"8.24.0"; with_zstd=true)
