version = v"23.1.4"

include("../common.jl")

# Built with GCC 10; see LLVM_full@23 for rationale.
build_tarballs(ARGS, configure_build(ARGS, version; assert=true, experimental_platforms=true)...;
               preferred_gcc_version=v"10", preferred_llvm_version=v"18", julia_compat="1.6")
# Build trigger: 10
