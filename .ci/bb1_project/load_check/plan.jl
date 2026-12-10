# Plans the load check of a BinaryBuilder (v1) project on a pull request.
#
#   julia plan.jl <meta.json> <plan.toml>
#
# From the metadata that `build_tarballs.jl --meta-json` wrote, it writes
#
#   platforms       for each platform that load-check agents might run on (see
#                   `load_check_platform()`), the triplets of the platforms whose builds
#                   they can load, as `generate_platforms.jl` spells them
#   julia_versions  the Julia versions to load the JLL on: every minor version that its
#                   `julia` compat allows, up to the latest release
#
# for `.buildkite/generator.jl`, which knows the platforms that have such agents.

using Downloads, TOML
include(joinpath(@__DIR__, "utils.jl"))

# Where Julia's releases are listed
const VERSIONS_URL = "https://julialang-s3.julialang.org/bin/versions.json"

# The minor version of the latest stable release of Julia v1.  If the list of releases
# cannot be downloaded, that of the Julia running this script, which the pipeline keeps
# close to the latest.
function latest_julia_minor()
    try
        versions = BinaryBuilder.JSON.parsefile(Downloads.download(VERSIONS_URL))
        stable = [VersionNumber(v) for (v, info) in versions if get(info, "stable", false)]
        return maximum(v.minor for v in stable if v.major == 1)
    catch e
        @warn("Cannot determine the latest Julia release from $(VERSIONS_URL)", exception=e)
        return VERSION.minor
    end
end

# Every minor version of Julia (as a version for the `JuliaCI/julia` Buildkite plugin) that
# the `julia` compat specifiers allow, up to the latest release `1.<latest_minor>`.  Each of
# them ships other versions of the JLLs that are standard libraries, so the JLL may fail to
# resolve on any one of them.  (General's AutoMerge installs a registered JLL on the oldest
# and the newest of them.)  There is no floor: a JLL that does not load on the oldest Julia
# it claims to support should raise its `julia_compat`.  There are several specifiers if
# the recipe calls `build_tarballs()` with different ones, and no versions if they only
# allow a Julia that is not released yet.
function julia_versions(julia_compats::Vector{<:AbstractString}, latest_minor::Integer)
    specs = Pkg.Types.semver_spec.(julia_compats)
    minors = filter(minor -> any(spec -> VersionNumber(1, minor, 99) in spec, specs), 0:latest_minor)
    return ["1.$(minor)" for minor in minors]
end

function main(meta_path, plan_path)
    _, merged = read_meta(meta_path)
    platforms = Dict{String,Vector{String}}()
    for platform in merged["platforms"]
        push!(get!(platforms, load_check_platform(platform), String[]), triplet(platform))
    end
    plan = Dict(
        "platforms" => platforms,
        "julia_versions" => julia_versions(String[vcat(merged["julia_compat"])...], latest_julia_minor()),
    )
    open(io -> TOML.print(io, plan), plan_path, "w")
end

main(ARGS...)
