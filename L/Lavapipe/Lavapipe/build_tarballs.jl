# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
include("../common.jl")

ygg_version = v"26.2.6"  # New JLL version: dropped Expat_jll.

build_lavapipe(ARGS, "Lavapipe", ygg_version; headless=false)
