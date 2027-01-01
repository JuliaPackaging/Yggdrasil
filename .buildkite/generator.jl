#!/bin/env julia
import Pkg

Base.set_active_project(@__DIR__)

const PROJECTS = copy(ARGS)
const DEBUG = !haskey(ENV, "BUILDKITE")
const IS_PR = get(ENV, "BUILDKITE_PULL_REQUEST", "false") != "false"
const SKIP_BUILD_COOKIE="[skip build]"
const SHOULD_REGISTER = !IS_PR

if IS_PR
    # If we're on a PR though, we look at the entire branch at once
    BASE_BRANCH = get(ENV, "BUILDKITE_PULL_REQUEST_BASE_BRANCH", "master")
    @assert !isempty(BASE_BRANCH)

    PR_NUMBER = ENV["BUILDKITE_PULL_REQUEST"]
    run(ignorestatus(`git fetch origin "refs/pull/$(PR_NUMBER)/head:refs/remotes/origin/pr/$(PR_NUMBER)"`))

    COMMIT_MSG = readchomp(`git show -s --format=%B origin/pr/$(PR_NUMBER)`)
else
    COMMIT_MSG = readchomp(`git show -s --format=%B`)
end

# Force ourselves to use the shared depot as well, if it exists
if isdir("/sharedcache/depot")
    push!(Base.DEPOT_PATH, "/sharedcache/depot")
end

# Instantiate, to install all necessary packages like YAML (not BinaryBuilder)
Pkg.instantiate()

using YAML

include("utils.jl")
include(joinpath(dirname(@__DIR__), ".ci", "platform_diff.jl"))

# Give a warning if the pkgserver is too far behind
check_pkgserver_latency()

SHOULD_REGISTER && check_register_access()

# Projects whose unchanged platforms reuse the tarballs of the previous release instead of
# being rebuilt, see `.ci/bb1_project/plan_reuse.jl`.
const REUSE_TARBALLS = Set{String}([
    "C/CUDA/CUDA_Compiler",
    "C/CUDA/CUDA_Runtime",
    "L/LLVM/Clang_unified",
    "L/LLVM/LLD_unified",
    "L/LLVM/LLVM_unified",
    "L/LLVM/LLVM_utils_unified",
])

# If there are scary projects we need to exclude, we list them here. (Used to contain `LLVM`)
EXCLUDED_NAMES = Set{String}([])

filter!(PROJECTS) do project
    if project ∈ EXCLUDED_NAMES
        @info("Skipping project since it is excluded.", project)
        return false
    end
    return true
end

# Immediately read in all projects, and ensure that they are either all BB2 projects, or none of them are:
bb2_projects = String[]
bb1_projects = String[]
for project in PROJECTS
    if uses_bb2(project)
        push!(bb2_projects, project)
    else
        push!(bb1_projects, project)
    end
end

function bb1_build_steps!(group_steps, project)
    # `L/LLVM/LLVM@14` has basename `LLVM@14`, but its tarballs and JLL are
    # named `LLVM`, which is what registration needs to find them.
    project_basename = basename(project)
    jll_name = first(split(project_basename, "@"))
    cleanup_metadata!(project_basename)

    # We always invoke a `build_tarballs.jl` file from its own directory to generate the platform list
    cd(project) do
        println("[$(project)] Generating meta.json...")
        json_path = "$(YGGDRASIL_BASE)/$(project_basename).meta.json"
        julia(`--compile=min ./build_tarballs.jl --meta-json="$(json_path)"`; julia_project = bb1_julia_project)

        # Generate platforms
        platforms_path = "$(YGGDRASIL_BASE)/$(project_basename).platforms.list"
        julia(`$(bb1_julia_project)/generate_platforms.jl "$(json_path)" $(platforms_path) $(bb1_julia_compat_path(project))`)

        IS_PR && bb1_platform_diff(project, json_path)

        if project in REUSE_TARBALLS && !contains(COMMIT_MSG, SKIP_BUILD_COOKIE)
            println("[$(project)] Determining which tarballs can be reused...")
            plan_path = "$(YGGDRASIL_BASE)/$(project_basename).reuse.json"
            julia(`$(bb1_julia_project)/plan_reuse.jl $(project) $(jll_name) $(json_path) $(platforms_path) $(plan_path)`)
        end

    end

    platforms = split(readchomp(joinpath(YGGDRASIL_BASE, "$(project_basename).platforms.list")))
    all_reused = isempty(platforms) && isfile(joinpath(YGGDRASIL_BASE, "$(project_basename).reuse.json"))
    if isempty(platforms) && !all_reused
        @error("Unable to determine the proper platforms", project_basename)
        exit(1)
    end

    should_skip_builds = contains(COMMIT_MSG, SKIP_BUILD_COOKIE)
    steps = []
    builds = BB1BuildStep[]
    for platform in platforms
        if !should_skip_builds
            println("[$(project)] $(platform): building")
            bs = BB1BuildStep(
                project_basename,
                project,
                platform,
            )
            push!(builds, bs)
            push!(steps, render(bs))
        end
    end
    bb1_load_checked(project) && bb1_load_check_steps!(steps, project, jll_name, builds)

    # If this is not a pull request, we're going to register this project
    if SHOULD_REGISTER
        push!(steps, wait_step())
        push!(steps, render(BB1RegisterStep(
            jll_name,
            project,
            should_skip_builds,
            length(platforms),
        )))
        #push!(steps, wait_step())
        #push!(steps, register_step(project_name, project, should_skip_builds, length(platforms)))
    end

    # Group this project's full build under `project_name`
    if !isempty(steps)
        push!(group_steps, group_step(project_basename, steps))
    end
end

# On pull requests, compare the platforms that `project` provides with those of the previous release of its
# JLL (see `.ci/platform_diff.jl`).  The comparison is logged in full, and a difference is
# annotated on the build.  Platforms that a release which is not
# breaking drops are an error: the builds are still launched, but this job fails in the
# end, see `PLATFORM_ERRORS`.  A failure to compare is not an error.
const PLATFORM_ERRORS = String[]
function bb1_platform_diff(project, json_path)
    try
        io = IOBuffer()
        julia(`$(bb1_julia_project)/platform_diff.jl $(project) $(json_path)`; stdout=io)
        style, message = split(String(take!(io)) * "\n", "\n"; limit=2)
        isempty(strip(message)) || annotate(message; style, context="platforms")
        style == "error" && push!(PLATFORM_ERRORS, project)
    catch err
        @error("Could not compare the platforms with the previous release", project, err)
    end
end

# The same for the packages of BinaryBuilder2 projects, from the platforms that
# `scheduler.jl` reports for them
function bb2_platform_diff(groups)
    try
        for project in sort!(collect(keys(groups))), p in groups[project]["packagings"]
            diff = try_platform_diff(p["name"], p["version"], p["platforms"])
            log_platform_diff(project, diff)
            message = platform_diff_message(project, diff)
            message === nothing || annotate(message; style=platform_diff_style(diff), context="platforms")
            diff["error"] && push!(PLATFORM_ERRORS, project)
        end
    catch err
        @error("Could not compare the platforms with the previous releases", err)
    end
end

# On pull requests, the JLL of a BinaryBuilder (v1) project is load-checked on each of the
# `BB1_LOAD_CHECK_PLATFORMS` that it has builds for: it is packaged, without deploying it,
# from those builds alone, then installed and loaded on agents of that platform, on the
# oldest and the newest Julia that its `julia` compat allows (see
# `load_check_julia_versions()`).  The check of a platform waits only for its builds.
# There is no check without builds, nor for the projects that reuse tarballs of their
# previous release, whose builds may not include the ones to load, nor on a Julia that the
# JLL cannot be checked on (see `is_load_checked()`).
bb1_load_checked(project) =
    IS_PR && !contains(COMMIT_MSG, SKIP_BUILD_COOKIE) && project ∉ REUSE_TARBALLS
bb1_julia_compat_path(project) = joinpath(YGGDRASIL_BASE, "$(basename(project)).julia_compat")

function bb1_load_check_steps!(steps, project, jll_name, build_steps)
    julia_compats = readlines(bb1_julia_compat_path(project))
    for (i, lp) in enumerate(BB1_LOAD_CHECK_PLATFORMS)
        # The first platform also checks the platform-independent JLLs
        loadable_builds = filter(build_steps) do bs
            is_build_for(lp.triplet, bs.platform) || (i == 1 && bs.platform == "any")
        end
        julia_versions = load_check_julia_versions(julia_compats, lp.oldest_julia)
        filter!(v -> is_load_checked(jll_name, v), julia_versions)
        (isempty(loadable_builds) || isempty(julia_versions)) && continue
        println("[$(project)] $(lp.triplet): load check on Julia $(join(julia_versions, ", "))")
        ps = BB1PackageStep(project, lp, loadable_builds)
        push!(steps, render(ps))
        for julia_version in julia_versions
            push!(steps, render(bb1_load_check_step(ps, julia_version)))
        end
    end
end

function bb2_build_steps!(group_steps, projects)
    # Invoke `scheduler.jl` to build up our list of jobs with their dependencies
    io = IOBuffer()
    julia(`$(bb2_julia_project)/scheduler.jl $(projects)`; julia_project=bb2_julia_project, stdout=io)
    schedule = YAML.load(String(take!(io)))
    groups = schedule["groups"]
    # The registry snapshots that the build and package hashes were computed against; every
    # step pins its registries to them, so that it computes the same hashes.
    registry_hashes = something(schedule["registry_hashes"], "")
    IS_PR && bb2_platform_diff(groups)

    # We will create one group per project, holding that project's builds
    build_steps = Dict{String,Vector{BB2BuildStep}}()
    for (group_name, group) in groups
        builds = BB2BuildStep[]
        for build in group["builds"]
            push!(builds, BB2BuildStep(
                build["name"],
                group_name,
                build["platform"],
                build["build_hash"],
                build["dependencies"],
                registry_hashes,
            ))
        end
        build_steps[group_name] = builds
        if !isempty(builds)
            push!(group_steps, group_step(group_name, render.(builds)))
        end
    end

    IS_PR && bb2_load_check_steps!(group_steps, groups, build_steps, registry_hashes)
    SHOULD_REGISTER || return

    # `register_package.jl` registers every package that a project's `build_tarballs.jl`
    # builds, so all packages of a project share one registration step, as do all projects
    # that build the same package (e.g. `G/Glibc/Glibc@2.17` and `Glibc@2.19`).  The step
    # registers its projects one after another, in dependency order and lowest version
    # first, so that the JLLs stack on top of each other in their repositories and in a
    # chain of registry PRs.
    for (name, packagings) in bb2_registration_groups(groups)
        names = Set(p["name"] for (_, p) in packagings)
        projects = registration_order(packagings)
        deps = vcat(
            # The registrations of other packages that must be registered first
            unique([bb2_register_key(bb2_registration_name(groups, dep))
                    for (_, p) in packagings for dep in p["dependencies"] if dep ∉ names]),
            # The builds of every project that this step registers
            [bs for project in projects for bs in build_steps[project]],
        )
        push!(group_steps, render(BB2RegisterStep(name, projects, deps, registry_hashes)))
    end
end

# The BinaryBuilder2 packages of `groups` (the output of `scheduler.jl`), partitioned into
# the sets that must be registered by a single step: packages built by the same project, and
# projects that build the same package, belong together.  Returns `name => packagings` pairs,
# sorted by name, where `packagings` holds `(project, packaging)` pairs and `name` joins the
# set's package names with `+`.
function bb2_registration_groups(groups)
    packagings = [(project, p) for (project, group) in groups for p in group["packagings"]]
    # Union-find over projects and package names
    parent = Dict{String,String}()
    find(x) = (p = get!(parent, x, x); p == x ? x : (parent[x] = find(p)))
    for (project, p) in packagings
        parent[find("project:$(project)")] = find("package:$(p["name"])")
    end
    sets = Dict{String,Vector{Tuple{String,Dict}}}()
    for (project, p) in packagings
        push!(get!(sets, find("package:$(p["name"])"), []), (project, p))
    end
    named = [join(sort(unique(p["name"] for (_, p) in set)), "+") => set for set in values(sets)]
    return sort(named; by = first)
end

# The name of the registration step (see `bb2_registration_groups()`) that registers `package`
function bb2_registration_name(groups, package::AbstractString)
    for (name, packagings) in bb2_registration_groups(groups)
        any(((_, p),) -> p["name"] == package, packagings) && return name
    end
    error("No registration step registers $(package)")
end

# The oldest Julia version (as `major.minor`) that the `julia` compat specifier allows, but
# at least v1.3, the oldest that JLLs with artifacts can support.  `load_jlls.jl` selects
# the JLLs to check on the oldest Julia versions the same way.
function oldest_julia(julia_compat::AbstractString)
    spec = Pkg.Types.semver_spec(julia_compat)
    oldest = max(minimum(VersionNumber(r.lower.t...) for r in spec.ranges), v"1.3")
    return "$(oldest.major).$(oldest.minor)"
end

# The projects that build `packagings` (`(project, packaging)` pairs), ordered so that each
# package comes after the packages of this build that it depends on.
function registration_order(packagings)
    names = Set(p["name"] for (_, p) in packagings)
    done = Set{String}()
    order = String[]
    remaining = sort(collect(packagings); by = ((_, p),) -> (p["name"], VersionNumber(p["version"])))
    while !isempty(remaining)
        idx = findfirst(((_, p),) -> all(d -> d ∈ done || d ∉ names || d == p["name"], p["dependencies"]), remaining)
        if idx === nothing
            error("Cyclic dependencies between the packages of this build: $(join([p["name"] for (_, p) in remaining], ", "))")
        end
        project, packaging = popat!(remaining, idx)
        if !any(((_, p),) -> p["name"] == packaging["name"], remaining)
            push!(done, packaging["name"])
        end
        project ∈ order || push!(order, project)
    end
    return order
end

# On pull requests, the JLLs with an artifact that the load-check agents can load (see
# `loadable_on_load_check_agent()` in `scheduler.jl`) are also registered, without
# deploying them, into a local universe, whose JLLs, with their artifacts and its registry,
# become a depot uploaded as an artifact.  Then the JLLs are installed from that depot and
# loaded.  These steps form the group "Package Tests".  The JLLs are registered with the
# artifacts of the builds that the check needs alone (see `load_check_extractions()` in
# `scheduler.jl`), selected by their hashes, so it waits only for those builds; if there
# are none, e.g. for a Windows-only build, there are no such steps.  A JLL that
# cannot be checked on a Julia version (see `is_load_checked()`) is not loaded on it, but
# still packaged, as others may depend on it; if there is nothing to load on any version,
# there are no such steps either.
function bb2_load_check_steps!(group_steps, groups, build_steps, registry_hashes)
    packagings = [(group_name, p) for (group_name, group) in groups for p in group["packagings"]]
    checked = filter(((_, p),) -> p["load_check"], packagings)
    isempty(checked) && return

    # Each JLL version is checked on the oldest Julia its `julia` compat allows, and every
    # JLL version on the latest Julia release, which is taken to be of the minor version that
    # runs BinaryBuilder (v1) here.
    jlls_on(julia_version) =
        [p for (_, p) in checked if is_load_checked(p["name"], julia_version)]
    jll_args(ps) = ["$(p["name"])_jll@$(p["version"])" for p in ps]
    oldest_julias = unique(
        oldest_julia(p["julia_compat"]) for (_, p) in checked
        if is_load_checked(p["name"], oldest_julia(p["julia_compat"]))
    )
    latest_jlls = jll_args(jlls_on(BB1_JULIA_VERSION))
    isempty(oldest_julias) && isempty(latest_jlls) && return

    checked_projects = Set(project for (project, _) in checked)
    loadable_hashes = Set(b["build_hash"] for (_, group) in groups for b in group["builds"] if b["load_check"])
    loadable_builds = [bs for builds in values(build_steps) for bs in builds if bs.build_hash ∈ loadable_hashes]
    ps = BB2PackageStep(
        filter(∈(checked_projects), registration_order(packagings)),
        loadable_builds,
        [bs.build_hash for bs in loadable_builds],
        [p["package_hash"] for (_, p) in checked],
        registry_hashes,
    )
    steps = [render(ps)]
    for julia_version in sort(oldest_julias; by=VersionNumber)
        jlls = jll_args(jlls_on(julia_version))
        push!(steps, render(bb2_load_check_step(julia_version, true, jlls, step_key(ps))))
    end
    isempty(latest_jlls) || push!(steps, render(bb2_load_check_step("1", false, latest_jlls, step_key(ps))))
    push!(group_steps, group_step("Package Tests", steps))
end

function build_steps!(group_steps, bb1_projects, bb2_projects)
    if !isempty(bb1_projects)
        # Ensure BB1 is instantiated
        julia(`-e "import Pkg; Pkg.instantiate(); Pkg.precompile()"`; julia_project=bb1_julia_project)

        # Each project is processed individually, with a group of builds for each platform.
        for project in bb1_projects
            bb1_build_steps!(group_steps, project)
        end
    end

    if !isempty(bb2_projects) && VERSION != VersionNumber(BB2_JULIA_VERSION)
        push!(group_steps, bb2_schedule_step(bb2_projects))
    elseif !isempty(bb2_projects)
        # Ensure BB2 is instantiated
        julia(`-e "import Pkg; Pkg.instantiate(); Pkg.precompile()"`; julia_project=bb2_julia_project)

        # For BB2, we jointly process all `build_tarballs.jl` files, building a dependency graph:
        bb2_build_steps!(group_steps, bb2_projects)
    end
end


group_steps = []
build_steps!(group_steps, bb1_projects, bb2_projects)

# Only upload the pipieline if we actually have something to upload
if !isempty(group_steps)
    upload_pipeline(Dict(:steps => group_steps))
end

# Fail only now, so that the builds run and show whether the remaining platforms work.
# The comparison only runs on pull requests, so this never happens on `master`.
if !isempty(PLATFORM_ERRORS)
    if contains(COMMIT_MSG, PLATFORM_DIFF_COOKIE)
        @warn("Platforms were dropped without a breaking release, as the commit message allows", PLATFORM_ERRORS)
    else
        @error("Platforms were dropped without a breaking release", PLATFORM_ERRORS)
        exit(1)
    end
end
