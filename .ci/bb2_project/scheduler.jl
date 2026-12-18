using BinaryBuilder2, YAML

# Given a list of projects (which each have a `build_tarballs.jl` file), use BB2's dry-run capability
# to get a list of `BuildConfig` objects.  We will then emit a structured output back to the calling
# script that allows it to emit buildkite jobs: the groups of builds and packagings, and the
# registry snapshots that their hashes were computed against.

# Start by ingesting all build_tarballs into `meta`
const YGGDRASIL_BASE = dirname(dirname(@__DIR__))
meta = BuildMeta(; verbose=false, dry_run=["build"])
for project in ARGS
    run_build_tarballs(meta, joinpath(YGGDRASIL_BASE, project, "build_tarballs.jl"))
end

package_names = [package_config.name for package_config in keys(meta.packagings)]
function get_dep_names(pr::PackageResult)
    dep_names = String[]
    for er in first.(values(pr.config.named_extractions))
        for ts in er.config.build.config.target_specs
            for dep in ts.dependencies
                if !isa(dep, JLLSource)
                    continue
                end

                dep_name = BinaryBuilder2.strip_jll_suffix(dep.package.name)
                if dep_name ∈ package_names
                    push!(dep_names, dep_name)
                end
            end
        end
    end
    return dep_names
end

function project_path(build_result::BuildResult)
    build_script_path = build_result.config.build_script_path
    if isfile(build_script_path)
       build_script_path = dirname(build_script_path)
    end
    return relpath(build_script_path, YGGDRASIL_BASE)
end

# Human-readable platform of a build, used in CI step labels.  This is the platform of the
# default target spec; builds that also target other platforms (e.g. cross-compilers, whose
# default spec is the host the compiler runs on) append those targets, e.g.
# `x86_64-linux-gnu => aarch64-linux-musl`.
function platform_label(config::BuildConfig)
    default_spec = BinaryBuilder2.get_default_target_spec(config)
    extra_specs = filter(ts -> isdisjoint(ts.flags, (:default, :native)), config.target_specs)
    return join([triplet(ts.platform.target) for ts in [default_spec; extra_specs]], " => ")
end

# The platform of the agents that load-check the JLLs (see `agent()` in `.buildkite/utils.jl`)
const LOAD_CHECK_PLATFORM = Platform("x86_64", "linux"; libc="glibc")

# Whether the JLL's wrapper can select an artifact of `platform` on the load-check agents.
# JLLs encode a `CrossPlatform` with the host as the base platform and the target in
# `target_*` tags, or, for a host of `any`, with the target as the base platform; only the
# base platform's architecture, OS and libc matter here, as the agent's other tags depend
# on the Julia version that runs the check.  The exception is `libgfortran_version`: every
# Julia that the check runs is taken to ship `libgfortran5`, so a build for another version
# (e.g. `LibGFortran_jll` of an older GCC) can't be selected.
loadable_on_load_check_agent(::AnyPlatform) = true
loadable_on_load_check_agent(cp::CrossPlatform) = loadable_on_load_check_agent(cp.encoded)
function loadable_on_load_check_agent(p::Platform)
    return is_load_check_platform(p) && something(libgfortran_version(p), v"5").major == 5
end
function is_load_check_platform(p::Platform)
    return arch(p) == arch(LOAD_CHECK_PLATFORM) && os(p) == os(LOAD_CHECK_PLATFORM) &&
           libc(p) == libc(LOAD_CHECK_PLATFORM)
end

# Whether `cp` targets the load-check agents' own platform, and not a sanitizer variant of it
targets_load_check_platform(cp::CrossPlatform) =
    isa(cp.target, Platform) && is_load_check_platform(cp.target) && !haskey(cp.target, "sanitize")

# The extractions of a package to load-check: all that are loadable on the load-check
# agents, except that of those that differ only in the target of their `CrossPlatform`, just
# one is kept.  The agent's platform has no `target_*` tags, so all of these match it, and
# Pkg installs only one.  The one that targets the agent's own platform is preferred, then
# the first by triplet, so that JLLs built for the same platforms share a build.  A
# `CrossPlatform` with a host of `any` is selected by its target, like an ordinary platform.
function load_check_extractions(package_result::PackageResult)
    selected = ExtractResult[]
    for extractions in values(package_result.config.named_extractions)
        by_host = Dict{String,Vector{ExtractResult}}()
        for er in extractions
            platform = er.config.platform
            loadable_on_load_check_agent(platform) || continue
            if isa(platform, CrossPlatform) && isa(platform.host, Platform)
                push!(get!(by_host, triplet(platform.host), ExtractResult[]), er)
            else
                push!(selected, er)
            end
        end
        for ers in values(by_host)
            preference(er) = (!targets_load_check_platform(er.config.platform), triplet(er.config.platform))
            push!(selected, argmin(preference, ers))
        end
    end
    return selected
end

# Next, iterate over `PackageResult` objects; each `PackageResult` will become a registration job,
# and the `BuildConfig`'s from each `PackageResult` will become a build job.  Note that we
# deduplicate `BuildConfig`'s because it's possible for a single build to be packaged into multiple
# separate JLLs.  A build is `load_check`ed if it provides any of the `load_check_extractions()`
# of its packages (an `AnyPlatform` extraction is packaged from only one of the builds that
# extract it), and a package if it has any; the load check packages the `load_check`ed
# packages from those builds alone, selected by their `build_hash` and `package_hash` (see
# `package_jlls.sh`).

# The archives that `build_result` exports for `package_result` (see `--archive-dir`), and
# what they hold, as `<file> <JLL> <artifact> <version> <platform>`.  The files are named by
# hashes alone, and `.ci/contents_diff/summarize.jl` needs to know what to compare them with.
function archives(package_result::PackageResult, build_result::BuildResult)
    config = package_result.config
    build_hash = spec_hash(build_result.config)
    return ["$(build_hash)-$(spec_hash(er.config))-artifact.tar.zst $(config.name) $(artifact) $(config.version) $(triplet(er.config.platform))"
            for (artifact, ers) in config.named_extractions for er in ers if er.config.build === build_result]
end

groups = Dict()
get_group(name) = get!(groups, name, Dict("builds" => [], "packagings" => []))

for (_, package_result) in meta.packagings
    package_deps = get_dep_names(package_result)
    checked_extractions = load_check_extractions(package_result)
    for build_result in collect_builds(package_result)
        group = get_group(project_path(build_result))
        build_hash = spec_hash(build_result.config)
        load_check = any(er -> er.config.build === build_result, checked_extractions)
        idx = findfirst(b -> b["build_hash"] == build_hash, group["builds"])
        if idx !== nothing
            # This build was already scheduled by another of its JLLs
            build = group["builds"][idx]
            union!(build["dependencies"], package_deps)
            append!(build["archives"], archives(package_result, build_result))
            build["load_check"] |= load_check
            continue
        end
        push!(group["builds"], Dict(
            "name" => build_result.config.src_name,
            "script" => build_result.config.build_script_path,
            "build_hash" => build_hash,
            "platform" => platform_label(build_result.config),
            "load_check" => load_check,
            "dependencies" => copy(package_deps),
            "archives" => archives(package_result, build_result),
        ))
    end
    group = get_group(project_path(first(collect_builds(package_result))))
    push!(group["packagings"], Dict(
        "name" => package_result.config.name,
        "version" => string(package_result.config.version),
        "package_hash" => spec_hash(package_result.config),
        "julia_compat" => package_result.config.julia_compat,
        "load_check" => !isempty(checked_extractions),
        "dependencies" => package_deps,
    ))
end

# The build hashes depend on the registries (see `spec_hash(::JLLSource)`), so the build,
# package and register steps pin their registries to the snapshots these hashes were
# computed against (`--registry-hashes`).  Otherwise a JLL registered in `General` in the
# meantime changes the build hashes, so that builds are skipped and registration rebuilds.
registry_snapshots = BinaryBuilder2.registry_hashes(meta.universe)

# Emit structured output that our caller can interpret.
# We use YAML because it already exists in the `.buildkite` project
YAML.write(stdout, Dict(
    "registry_hashes" => join(["$(name)=$(tree)" for (name, tree) in sort(collect(registry_snapshots))], ","),
    "groups" => groups,
))
