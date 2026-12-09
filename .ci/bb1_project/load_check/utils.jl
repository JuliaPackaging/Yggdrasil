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

# The platform whose load-check agents can load a build for platform `p`, as the base
# triplet that names it in `BB1_LOAD_CHECK_PLATFORMS` of `.buildkite/utils.jl`, e.g.
# `x86_64-linux-gnu` or `aarch64-apple-darwin`; `any` for a platform-independent build.
# Only the architecture, OS, libc and call ABI matter here: which of a platform's other
# variants (C++ string ABI, libgfortran version, Julia version, ...) gets loaded depends on
# the Julia that runs the check, so all of them are packaged.
load_check_platform(::AnyPlatform) = "any"
function load_check_platform(p::AbstractPlatform)
    base = filter(((tag, value),) -> tag in ("libc", "call_abi"), tags(p))
    return triplet(Platform(arch(p), os(p); (Symbol(tag) => value for (tag, value) in base)...))
end
