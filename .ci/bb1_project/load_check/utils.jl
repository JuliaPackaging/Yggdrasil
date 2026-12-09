# Shared by `plan.jl` and `package_jll.jl`.

using BinaryBuilder, BinaryBuilderBase, Pkg
using Base.BinaryPlatforms

# The build metadata that `build_tarballs.jl --meta-json` wrote, one JSON object per line:
# each object on its own, and all of them merged.
function read_meta(path::AbstractString)
    objs = [BinaryBuilder.JSON.parse(line; dicttype=Dict) for line in eachline(path) if !isempty(strip(line))]
    merged = BinaryBuilder.merge_json_objects(deepcopy(objs))
    BinaryBuilder.cleanup_merged_object!(merged)
    BinaryBuilder.cleanup_merged_object!.(objs)
    return objs, merged
end

# Whether the load-check agents (x86_64 Linux, glibc) can load a build for platform `p`.
# Only the architecture, OS and libc matter here: which of a platform's other variants
# (C++ string ABI, libgfortran version, Julia version, ...) gets loaded depends on the Julia
# that runs the check, so all of them are packaged.
loadable_on_load_check_agent(::AnyPlatform) = true
loadable_on_load_check_agent(p::AbstractPlatform) =
    arch(p) == "x86_64" && os(p) == "linux" && libc(p) == "glibc"
