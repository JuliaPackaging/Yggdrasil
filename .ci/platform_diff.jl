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

function registered_versions(jll)
    versions = VersionNumber[]
    for reg in Pkg.Registry.reachable_registries()
        for uuid in Pkg.Registry.uuids_from_name(reg, jll)
            pkg = reg[uuid]
            # The registry became an argument in Julia v1.13
            info = hasmethod(Pkg.Registry.registry_info, Tuple{typeof(reg),typeof(pkg)}) ?
                   Pkg.Registry.registry_info(reg, pkg) : Pkg.Registry.registry_info(pkg)
            append!(versions, [v for (v, vinfo) in info.version_info if !vinfo.yanked])
        end
    end
    return versions
end

# The release that `version` follows: the highest registered one that is not above it,
# whatever its build number.  A rebuild of a registered version follows that version.
function previous_version(versions, version::VersionNumber)
    candidates = filter(v -> Base.thispatch(v) <= Base.thispatch(version), versions)
    return isempty(candidates) ? nothing : maximum(candidates)
end

# Whether `version` is a breaking release with respect to `previous`, by Pkg's rules: the
# leftmost nonzero component of `version` (of major, minor and patch) differs, or a
# component before it
function is_breaking(previous::VersionNumber, version::VersionNumber)
    previous.major == version.major || return true
    version.major == 0 || return false
    previous.minor == version.minor || return true
    version.minor == 0 || return false
    return previous.patch != version.patch
end

# The TOML file at `url`, or `nothing` if there is no such file.  Any other failure throws,
# so that a release is never compared by the wrong file, and the time limit keeps an
# unresponsive server from holding up the builds, which are launched after the comparison.
function fetch_toml(url; timeout = 30)
    io = IOBuffer()
    response = Downloads.request(url; output = io, timeout, throw = false)
    response isa Downloads.Response || throw(response)
    response.status == 404 && return nothing
    response.status == 200 || error("HTTP status $(response.status) for $(url)")
    return TOML.parse(String(take!(io)))
end

# The platforms of release `version` of `name`, and the file that lists them.  `fetch`
# returns the parsed file at a URL, or `nothing` if it doesn't exist.
# BinaryBuilder2's JLLs list all sorts of artifacts in their `Artifacts.toml`, but have a
# `JLL.toml` with one build per platform.
function released_platforms(name, version; fetch = fetch_toml)
    tag = "$(name)-v$(version)"
    raw = "https://raw.githubusercontent.com/JuliaBinaryWrappers/$(name)_jll.jl/$(replace(tag, "+" => "%2B"))"
    jll_toml = fetch("$(raw)/JLL.toml")
    jll_toml === nothing || return jll_toml_platforms(jll_toml), "JLL.toml"
    artifacts = fetch("$(raw)/Artifacts.toml")
    artifacts === nothing || return artifacts_toml_platforms(artifacts, name), "Artifacts.toml"
    return nothing, nothing
end

"""
    platform_diff(name, version, platforms; versions, fetch)

Compare `platforms`, the triplets that a build of version `version` of the JLL `name`
provides, with the platforms of its previous release.  Returns a `Dict` with

* `jll` and `version`: what is being built
* `platforms`: the platforms it provides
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
                       versions = registered_versions("$(name)_jll"), fetch = fetch_toml)
    built = unique(p -> p.key, ComparedPlatform.(platforms))
    result = Dict{String,Any}(
        "jll" => "$(name)_jll", "version" => string(version),
        "platforms" => sort!([p.name for p in built]),
        "previous" => nothing, "added" => String[], "removed" => String[],
        "variants_added" => String[], "variants_removed" => String[],
        "same" => nothing, "breaking" => nothing, "error" => false, "reason" => "",
    )
    previous = previous_version(versions, version)
    if previous === nothing
        result["reason"] = isempty(versions) ? "$(name)_jll has not been registered yet" :
                           "$(name)_jll has no registered version up to $(version)"
        return result
    end
    released, source = released_platforms(name, previous; fetch)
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
            "jll" => "$(name)_jll", "version" => string(version), "platforms" => sort(String.(platforms)),
            "previous" => nothing, "added" => String[], "removed" => String[],
            "variants_added" => String[], "variants_removed" => String[], "same" => nothing,
            "breaking" => nothing, "error" => false,
            "reason" => "comparison failed: $(first(sprint(showerror, err), 200))",
        )
    end
end

# A minimal JSON writer, for the values above
to_json(::Nothing) = "null"
to_json(x::Bool) = string(x)
to_json(x::AbstractString) = "\"" * escape_string(replace(x, r"[^\x20-\x7e]" => "?"), '"') * "\""
to_json(x::AbstractVector) = "[" * join(to_json.(x), ", ") * "]"
to_json(x::AbstractDict) =
    "{" * join(["$(to_json(k)): $(to_json(x[k]))" for k in sort!(collect(keys(x)))], ", ") * "}"

# Write the comparisons for the JLLs of `project` to `path`
function write_platform_diff(path, project, diffs)
    write(path, to_json(Dict{String,Any}("project" => project, "jlls" => diffs)), "\n")
end

# What to tell a human about a comparison: nothing if the platforms are the same
function platform_diff_message(project, diff)
    diff["same"] === false || return nothing
    list(platforms) = join(("`$(p)`" for p in platforms), ", ")
    # Variants are many, and all of them are in the uploaded file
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
