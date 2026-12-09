# Plans the load check of a BinaryBuilder (v1) project on a pull request.
#
#   julia plan.jl <meta.json> <plan.toml>
#
# From the metadata that `build_tarballs.jl --meta-json` wrote, it writes
#
#   platforms       the triplets of the platforms whose builds the load-check agents can
#                   load (see `loadable_on_load_check_agent()`), as `generate_platforms.jl`
#                   spells them; the JLL is packaged from these builds alone
#   julia_versions  the Julia versions to load the JLL on: the oldest and the newest that
#                   its `julia` compat allows, and the LTS release if it allows that
#
# for `.buildkite/generator.jl`.  Without such a platform, there is nothing to check.

using TOML
include(joinpath(@__DIR__, "utils.jl"))

# The current long-term support release of Julia
const LTS_JULIA = v"1.10"

# The oldest and the newest Julia (as a version for the `JuliaCI/julia` Buildkite plugin)
# that the `julia` compat specifier allows, and between them `LTS_JULIA` if it allows that.  There is no floor: a JLL that does not load on
# the oldest Julia it claims to support should raise its `julia_compat`.
function julia_versions(julia_compat::AbstractString)
    spec = Pkg.Types.semver_spec(julia_compat)
    allowed(minor) = VersionNumber(1, minor, 99) in spec
    minors = filter(allowed, 0:99)
    isempty(minors) && error("The julia compat \"$(julia_compat)\" allows no Julia v1")
    # A compat without an upper bound within v1 is checked on the latest release
    newest = allowed(99) ? "1" : "1.$(maximum(minors))"
    lts = LTS_JULIA.minor in minors ? ["1.$(LTS_JULIA.minor)"] : String[]
    return unique(["1.$(minimum(minors))"; lts; newest])
end

function main(meta_path, plan_path)
    _, merged = read_meta(meta_path)
    platforms = filter(loadable_on_load_check_agent, merged["platforms"])
    plan = Dict(
        "platforms" => triplet.(platforms),
        "julia_versions" => isempty(platforms) ? String[] : julia_versions(merged["julia_compat"]),
    )
    open(io -> TOML.print(io, plan), plan_path, "w")
end

main(ARGS...)
