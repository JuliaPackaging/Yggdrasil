# Compare the platforms that a build provides with those of the JLL's previous release.
#
# A recipe's diff does not show which platforms a JLL ends up supporting: the list is
# usually computed (`supported_platforms()`, filters, expansions) and changes with
# BinaryBuilder itself.  So compare the results instead: the platforms that this build
# provides, as BinaryBuilder evaluated them, against those of the release that it follows,
# the highest registered version that is not above the one being built.
#
# What counts is the base platform: architecture, OS, libc and call ABI.  A base platform
# is provided as long as any artifact is built for it.  Its other tags (`julia_version`,
# `libgfortran_version`, `cxxstring_abi`, `mpi`, `cuda`, ...) make variants, which are
# reported but never an error: they follow shared infrastructure, such as the Julia
# versions that libjulia_jll supports or the libgfortran versions that BinaryBuilder
# expands to, rather than the recipe.
#
# Adding a base platform is fine.  Dropping one breaks whoever uses the JLL there, so it
# is an error unless the version being built is a breaking release with respect to the
# previous one, by Pkg's rules: a new major version, a new minor version of v0.x, or a
# new patch version of v0.0.x.
#
# This file only uses standard libraries, so that both BinaryBuilder environments and
# `.buildkite/generator.jl` can include it.

using Downloads, Pkg, TOML
using Base.BinaryPlatforms

# Tags that don't tell platforms apart for this purpose.  BinaryBuilder2 records the OS
# version it built against (`aarch64-apple-darwin20`), BinaryBuilder doesn't; the same
# goes for the target of a cross-platform artifact, such as a compiler.
const PLATFORM_DIFF_IGNORED_TAGS = ("os_version", "target_os_version")

# The key of `AnyPlatform()`, whose artifact every platform can use
const ANY_PLATFORM_KEY = "any"

struct ComparedPlatform
    key::String      # identifies the platform, a variant of its base platform
    name::String     # how it is shown
    base::String     # identifies the base platform
    base_name::String
end

# The tags of a base platform.  Only Linux has several libcs, and BinaryBuilder2 alone
# records the one of Windows.
function base_tags(tags::AbstractDict)
    names = get(tags, "os", "") == "linux" ? ("arch", "os", "libc", "call_abi") : ("arch", "os", "call_abi")
    return Dict{String,String}(k => tags[k] for k in names if haskey(tags, k))
end

tags_key(tags::AbstractDict) = join(sort!(["$(k)=$(v)" for (k, v) in tags]), ",")

function tags_triplet(tags::AbstractDict)
    return try
        triplet(Platform(tags["arch"], tags["os"], filter(((k, _),) -> k ∉ ("arch", "os"), tags)))
    catch
        tags_key(tags)
    end
end

function ComparedPlatform(tags::AbstractDict, name)
    base = base_tags(tags)
    key = tags_key(filter(((k, _),) -> k ∉ PLATFORM_DIFF_IGNORED_TAGS, tags))
    return ComparedPlatform(key, name, tags_key(base), tags_triplet(base))
end

# A platform given as a triplet, as in `meta.json` and `JLL.toml`
function ComparedPlatform(triplet::AbstractString)
    platform = try
        parse(Platform, triplet)
    catch
        # `any`, or something Julia doesn't know
        return ComparedPlatform(String(triplet), String(triplet), String(triplet), String(triplet))
    end
    return ComparedPlatform(Dict{String,String}(tags(platform)), String(triplet))
end

# The platforms of the artifact `name` in an `Artifacts.toml`
function artifacts_toml_platforms(artifacts::AbstractDict, name)
    entries = get(artifacts, name, nothing)
    entries === nothing && return ComparedPlatform[]
    entries isa AbstractVector || return [ComparedPlatform(ANY_PLATFORM_KEY)]
    return map(entries) do entry
        tags = Dict{String,String}(k => string(v) for (k, v) in entry
                                   if k ∉ ("git-tree-sha1", "download", "lazy"))
        # An artifact for `AnyPlatform()` has no platform tags
        isempty(tags) && return ComparedPlatform(ANY_PLATFORM_KEY)
        ComparedPlatform(tags, tags_triplet(tags))
    end
end

# The platforms of the builds in a `JLL.toml`, which BinaryBuilder2 writes
jll_toml_platforms(jll_toml::AbstractDict) =
    [ComparedPlatform(build["platform"]) for build in get(jll_toml, "builds", [])]

# The registered releases of `jll` that are not yanked, each with the `uuid` and the `tree`
# hash that identify its source on a package server
function registered_releases(jll)
    releases = NamedTuple[]
    for reg in Pkg.Registry.reachable_registries()
        for uuid in Pkg.Registry.uuids_from_name(reg, jll)
            pkg = reg[uuid]
            # The registry became an argument in Julia v1.13
            info = hasmethod(Pkg.Registry.registry_info, Tuple{typeof(reg),typeof(pkg)}) ?
                   Pkg.Registry.registry_info(reg, pkg) : Pkg.Registry.registry_info(pkg)
            append!(releases, [(; version, uuid, tree = vinfo.git_tree_sha1)
                               for (version, vinfo) in info.version_info if !vinfo.yanked])
        end
    end
    return releases
end

# The release that `version` follows: the highest registered one that is not above it,
# whatever its build number.  A rebuild of a registered version follows that version.
function previous_release(releases, version::VersionNumber)
    candidates = filter(r -> Base.thispatch(r.version) <= Base.thispatch(version), releases)
    return isempty(candidates) ? nothing : argmax(r -> r.version, candidates)
end

# Whether `version` is a breaking release with respect to `previous`, by Pkg's rules: a new
# major version, a new minor version of v0.x, or a new patch version of v0.0.x
function is_breaking(previous::VersionNumber, version::VersionNumber)
    return (previous.major != version.major) ||
        (previous.major == 0 && (
            (previous.minor != version.minor) ||
            (previous.minor == 0 && previous.patch != version.patch)))
end

# Download `url` to `path`; `false` if there is no such file (HTTP status 404).  A failure
# that may pass (no response, status 429 or 5xx) is retried; any other failure, or one
# that remains, throws.  The time limit keeps an unresponsive server from holding up the
# builds, which are launched after the comparison.
function download_file(url, path; timeout = 30, retries = 2, delay = 2)
    for attempt in 0:retries
        attempt > 0 && sleep(delay * attempt)
        response = Downloads.request(url; output = path, timeout, throw = false)
        if response isa Downloads.Response
            response.status == 404 && return false
            response.status == 200 && return true
            transient = response.status == 429 || response.status >= 500
            (transient && attempt < retries) || error("HTTP status $(response.status) for $(url)")
        else
            attempt < retries || throw(response)
        end
        @warn "Retrying $(url)" attempt = attempt + 1 response
    end
end

# The files that list the platforms of a JLL
const PLATFORM_FILES = ("JLL.toml", "Artifacts.toml")

# Those of the `PLATFORM_FILES` that the source of `release` has, parsed, by name, or
# `nothing` if the package server doesn't have the release.  The package server is what
# the rest of CI already depends on, and it serves the source by the hashes in the
# registry, so nothing here depends on GitHub or on how releases are tagged there.
function fetch_platform_files(release; kwargs...)
    server = something(Pkg.pkg_server(), "https://pkg.julialang.org")
    return mktempdir() do dir
        tarball, source = joinpath(dir, "source.tar.gz"), joinpath(dir, "source")
        download_file("$(server)/package/$(release.uuid)/$(release.tree)", tarball; kwargs...) || return nothing
        Pkg.PlatformEngines.unpack(tarball, source)
        Dict{String,Any}(file => TOML.parsefile(joinpath(source, file))
                         for file in PLATFORM_FILES if isfile(joinpath(source, file)))
    end
end

# The platforms of `release` of the JLL `name`, and the file that lists them.  `fetch`
# returns the parsed `PLATFORM_FILES` of a release, or `nothing` if it can't be found.
# BinaryBuilder2's JLLs list all sorts of artifacts in their `Artifacts.toml`, but have a
# `JLL.toml` with one build per platform.
function released_platforms(name, release; fetch = fetch_platform_files)
    files = something(fetch(release), Dict{String,Any}())
    haskey(files, "JLL.toml") && return jll_toml_platforms(files["JLL.toml"]), "JLL.toml"
    haskey(files, "Artifacts.toml") && return artifacts_toml_platforms(files["Artifacts.toml"], name), "Artifacts.toml"
    return nothing, nothing
end

"""
    platform_diff(name, version, platforms; releases, fetch)

Compare `platforms`, the triplets that a build of version `version` of the JLL `name`
provides, with the platforms of its previous release.  Returns a `Dict` with

* `jll` and `version`: what is being built
* `previous`: the `version`, `tag` and `source` (the file that lists the platforms) of the
  release it was compared with, or `nothing` if there was no comparison
* `added`, `removed`: the base platforms (architecture, OS, libc, call ABI) that only this
  build, or only that release, provides
* `variants_added`, `variants_removed`: the same for the platforms with all their tags, on
  the base platforms that both provide
* `same`: whether there are none of those four, or `nothing` if there was no comparison
* `breaking`: whether this is a breaking release with respect to `previous` (see
  `is_breaking()`), or `nothing` if there was no comparison
* `error`: whether base platforms were removed in a release that is not breaking
* `reason`: why there was no comparison, otherwise empty
"""
function platform_diff(name, version::VersionNumber, platforms;
                       releases = registered_releases("$(name)_jll"), fetch = fetch_platform_files)
    built = unique(p -> p.key, ComparedPlatform.(platforms))
    result = Dict{String,Any}(
        "jll" => "$(name)_jll", "version" => string(version),
        "previous" => nothing, "added" => String[], "removed" => String[],
        "variants_added" => String[], "variants_removed" => String[],
        "same" => nothing, "breaking" => nothing, "error" => false, "reason" => "",
    )
    release = previous_release(releases, version)
    if release === nothing
        result["reason"] = isempty(releases) ? "$(name)_jll has not been registered yet" :
                           "$(name)_jll has no registered version up to $(version)"
        return result
    end
    previous = release.version
    released, source = released_platforms(name, release; fetch)
    if released === nothing || isempty(released)
        result["reason"] = "cannot read the platforms of $(name)-v$(previous)"
        return result
    end
    result["previous"] = Dict{String,Any}(
        "version" => string(previous), "tag" => "$(name)-v$(previous)", "source" => source,
    )
    built_keys, released_keys = Set(p.key for p in built), Set(p.key for p in released)
    built_bases, released_bases = Set(p.base for p in built), Set(p.base for p in released)
    names(platforms) = sort!(unique!(collect(String, platforms)))
    result["added"] = names(p.base_name for p in built if p.base ∉ released_bases)
    result["variants_added"] = names(p.name for p in built if p.key ∉ released_keys && p.base ∈ released_bases)
    # An artifact for `any` serves every platform the release had, e.g. when a header-only
    # JLL stops building the same files once per platform
    if ANY_PLATFORM_KEY ∉ built_keys
        result["removed"] = names(p.base_name for p in released if p.base ∉ built_bases)
        result["variants_removed"] = names(p.name for p in released if p.key ∉ built_keys && p.base ∈ built_bases)
    end
    result["same"] = all(isempty(result[k]) for k in ("added", "removed", "variants_added", "variants_removed"))
    result["breaking"] = is_breaking(previous, version)
    result["error"] = !isempty(result["removed"]) && !result["breaking"]
    return result
end

# Like `platform_diff()`, but a failure becomes the `reason`
function try_platform_diff(name, version, platforms; kwargs...)
    return try
        platform_diff(name, VersionNumber(version), platforms; kwargs...)
    catch err
        @error "Could not compare the platforms of $(name)" exception=(err, catch_backtrace())
        Dict{String,Any}(
            "jll" => "$(name)_jll", "version" => string(version),
            "previous" => nothing, "added" => String[], "removed" => String[],
            "variants_added" => String[], "variants_removed" => String[], "same" => nothing,
            "breaking" => nothing, "error" => false,
            "reason" => "comparison failed: $(first(sprint(showerror, err), 200))",
        )
    end
end

# Log a comparison in full; `platform_diff_message()` shortens the variants.  This goes to
# `stderr`, as `.ci/bb1_project/platform_diff.jl` prints the message to `stdout`.
function log_platform_diff(project, diff; io = stderr)
    jll = "$(project): `$(diff["jll"])` v$(diff["version"])"
    previous = diff["previous"]
    if previous === nothing
        println(io, "$(jll): platforms not compared: $(diff["reason"])")
        return
    end
    println(io, "$(jll): platforms compared with the $(previous["source"]) of `$(previous["tag"])`",
            diff["same"] ? ": the same" : "")
    for (key, title) in (("removed", "platforms no longer provided"), ("added", "platforms newly provided"),
                         ("variants_removed", "variants no longer provided"), ("variants_added", "variants newly provided"))
        isempty(diff[key]) && continue
        println(io, "  $(title) ($(length(diff[key]))):")
        foreach(p -> println(io, "    ", p), diff[key])
    end
end

# What to tell a human about a comparison: nothing if the platforms are the same
function platform_diff_message(project, diff)
    diff["same"] === false || return nothing
    list(platforms) = join(("`$(p)`" for p in platforms), ", ")
    # Variants are many, and all of them are in the log, see `log_platform_diff()`
    function variants(platforms; limit = 6)
        length(platforms) <= limit && return list(platforms)
        return "$(list(first(platforms, limit))) and $(length(platforms) - limit) more"
    end
    count(platforms) = length(platforms) == 1 ? "1 variant" : "$(length(platforms)) variants"
    previous = diff["previous"]["tag"]
    lines = ["**$(project)**: `$(diff["jll"])` v$(diff["version"]) does not provide the same artifacts as `$(previous)`."]
    isempty(diff["removed"]) || push!(lines, "- no longer provided: $(list(diff["removed"]))")
    isempty(diff["added"]) || push!(lines, "- newly provided: $(list(diff["added"]))")
    isempty(diff["variants_removed"]) ||
        push!(lines, "- $(count(diff["variants_removed"])) no longer provided: $(variants(diff["variants_removed"]))")
    isempty(diff["variants_added"]) ||
        push!(lines, "- $(count(diff["variants_added"])) newly provided: $(variants(diff["variants_added"]))")
    if diff["error"]
        push!(lines, "", """
            Dropping platforms is a breaking change, but moving from the existing \
            v$(diff["previous"]["version"]) to v$(diff["version"]) is not a breaking release. \
            To fix, either restore the platforms, increment the version to a breaking SemVer \
            release, or put `$(PLATFORM_DIFF_COOKIE)` into the commit message.""")
    end
    return join(lines, "\n") * "\n\n"
end
platform_diff_style(diff) = diff["error"] ? "error" :
    isempty(diff["removed"]) && isempty(diff["variants_removed"]) ? "info" : "warning"

# In the commit message, this lets a release that is not breaking drop platforms
const PLATFORM_DIFF_COOKIE = "[drop platforms]"
