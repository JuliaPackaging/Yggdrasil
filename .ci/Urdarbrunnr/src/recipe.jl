"""
    SourceRef

One source of a recipe, as the recipe itself reports it through
`--meta-json`.

- `kind`: `"archive"`, `"file"`, or `"git"`
- `urls`: where it is downloaded from — more than one when the recipe lists
  mirrors
- `hash`: a SHA256 hex digest for archive/file sources, a commit SHA for git
  sources
"""
struct SourceRef
    kind::String
    urls::Vector{String}
    hash::String
end

"""
    RecipeMetadata

What a `build_tarballs.jl` evaluates to: its `name`, `version`, and
[`SourceRef`](@ref)s. Directory sources have no version-dependent content
and are left out.
"""
struct RecipeMetadata
    name::String
    version::VersionNumber
    sources::Vector{SourceRef}
end

"""
    recipe_metadata(recipe_path; project=Base.active_project()) -> RecipeMetadata

Evaluate the recipe by running it with BinaryBuilder's `--meta-json` flag in
the `project` environment, which runs the entire script and emits the build
metadata without building anything. This is both how the sources of a
recipe are discovered, however its URLs happen to be computed, and how an
updated recipe is validated. Declines (with the script's output) if the
recipe fails to run.
"""
function recipe_metadata(recipe_path::AbstractString; project::AbstractString=Base.active_project())
    mktempdir() do dir
        json = joinpath(dir, "meta.json")
        cmd = Cmd(`$(Base.julia_cmd()) --project=$project --startup-file=no
                   $(basename(recipe_path)) --meta-json=$json`; dir=dirname(abspath(recipe_path)))
        # Nothing but `project` (and the standard library) should be loadable
        cmd = addenv(cmd, "JULIA_LOAD_PATH" => nothing, "JULIA_PROJECT" => nothing)
        out = IOBuffer()
        ok = success(pipeline(cmd; stdout=out, stderr=out))
        # The environment is known to work (see `recipe_project`), so this is the recipe's doing
        ok && isfile(json) ||
            decline("$recipe_path does not evaluate; `--meta-json` failed with:\n$(String(take!(out)))")
        return parse_metadata(read(json, String))
    end
end

"Parse BinaryBuilder's `--meta-json` output (the last line, if a recipe emits several builds)."
function parse_metadata(json::AbstractString)
    lines = filter(!isempty, strip.(split(json, '\n')))
    isempty(lines) && error("`--meta-json` produced no output")
    meta = JSON.parse(String(last(lines)))
    sources = SourceRef[]
    for src in meta["sources"]
        kind = src["type"]
        kind == "directory" && continue
        url = src["url"]
        urls = url isa AbstractString ? [String(url)] : collect(String, url)
        push!(sources, SourceRef(kind, urls, src["hash"]))
    end
    return RecipeMetadata(meta["name"], VersionNumber(chopprefix(meta["version"], "v")), sources)
end

"""
    VersionSpec

How a recipe's text defines its version, so that it can be rewritten with
minimal textual edits that preserve formatting.

- `current`: the recipe's current version
- `literal`: whether `version` itself is a `v"..."` literal, as opposed to
  being computed as `VersionNumber(some_string)`
- `strings`: the names of the version *strings* to rewrite: the one
  `version` is computed from, and any string variable named like a version
  whose value agrees with `version` (such as `upstream_version = "1.2.15.3"`
  next to `version = v"1.2.15"`)
"""
struct VersionSpec
    current::VersionNumber
    literal::Bool
    strings::Vector{Symbol}
end

"""
    version_spec(text; path="build_tarballs.jl") -> VersionSpec

Find how the recipe `text` defines its version from its top-level
assignments. Declines recipes that define it in any way other than a
`v"..."` literal or `VersionNumber(str)` of a string literal `str`.
"""
function version_spec(text::AbstractString; path::AbstractString="build_tarballs.jl")
    ast = Meta.parseall(text; filename=path)
    assignments = [(ex.args[1], ex.args[2]) for ex in ast.args
                   if Meta.isexpr(ex, :(=), 2) && ex.args[1] isa Symbol]
    string_literals = Dict{Symbol,String}()
    for (lhs, rhs) in assignments
        rhs isa String && !haskey(string_literals, lhs) && (string_literals[lhs] = rhs)
    end
    i = findfirst(((lhs, _),) -> lhs === :version, assignments)
    i === nothing && unsupported(path, "no top-level `version = ...` assignment found")
    rhs = assignments[i][2]

    strings = Symbol[]
    if Meta.isexpr(rhs, :macrocall) && rhs.args[1] === Symbol("@v_str")
        current = VersionNumber(rhs.args[end]::String)
        literal = true
    elseif Meta.isexpr(rhs, :call, 2) && rhs.args[1] === :VersionNumber &&
           haskey(string_literals, rhs.args[2])
        var = rhs.args[2]::Symbol
        current = tryparse(VersionNumber, string_literals[var])
        current === nothing &&
            unsupported(path, "`$var = $(repr(string_literals[var]))` is not a valid version number")
        literal = false
        push!(strings, var)
    else
        unsupported(path, "`version` is neither a literal `v\"...\"` nor `VersionNumber` of a " *
                          "string literal (got `$rhs`); computed versions are out of scope")
    end
    # Fuller upstream spellings of the same version that sit next to it
    for (var, str) in sort!(collect(string_literals); by=first)
        (var in strings || var === :version) && continue
        occursin(r"version"i, string(var)) && leading_version(str) == current && push!(strings, var)
    end
    return VersionSpec(current, literal, strings)
end

"""
    bump_version(text, requested; path="build_tarballs.jl") -> String

Return the recipe `text` with its version rewritten to `requested` (see
[`version_spec`](@ref) for what gets rewritten). Declines when `requested`
is not newer than the current version, or when it has more to it than a
`VersionNumber` holds and the recipe has no version string to carry it.
"""
function bump_version(text::AbstractString, requested::RequestedVersion;
                      path::AbstractString="build_tarballs.jl")
    spec = version_spec(text; path)
    requested.version == spec.current &&
        decline("the recipe is already at $(spec.current)")
    requested.version > spec.current ||
        decline("the requested version $requested is not newer than the recipe's current $(spec.current)")
    requested.exact || !isempty(spec.strings) ||
        decline("the requested version $requested is not a plain major.minor.patch number, and the " *
                "recipe has no upstream version string to hold it; only its `version = v\"$(spec.current)\"`")

    if spec.literal
        new = requested.exact ? requested.raw : string(requested.version)
        text = replace_once(text, r"^(version[ \t]*=[ \t]*)v\"[^\"]+\""m,
                            SubstitutionString("\\1v\"$new\""), "`version = v\"...\"`", path)
    end
    for var in spec.strings
        text = replace_once(text, Regex("^($var[ \\t]*=[ \\t]*)\"[^\"]*\"", "m"),
                            SubstitutionString("\\1\"$(requested.raw)\""), "`$var = \"...\"`", path)
    end
    return text
end

function replace_once(text, pattern, replacement, what, path)
    occursin(pattern, text) || unsupported(path, "could not locate the $what line for rewriting")
    return replace(text, pattern => replacement; count=1)
end

"""
    update_recipe!(recipe_path, requested; metadata=recipe_metadata,
                   archive_hash=archive_sha256, git_commit=resolve_git_tag)
        -> (; name, old_version, new_version)

Update the recipe file in place to the `requested` version:

1. evaluate the recipe as it stands (`metadata(recipe_path)`),
2. bump its version ([`bump_version`](@ref)) and evaluate it again to learn
   where the sources of the new version come from,
3. replace the hash of every source that moved: `archive_hash(urls)` for
   archive/file sources and `git_commit(url, current_commit,
   current_version, requested)` for git sources, and
4. evaluate the result a final time, checking it reports the new version
   and hashes.

Sources that do not depend on the version are left alone. The file is
restored if anything fails or the update is [`Declined`](@ref). The
evaluator and hash resolvers are keyword arguments so tests can inject fakes.
"""
function update_recipe!(recipe_path::AbstractString, requested::RequestedVersion;
                        metadata=recipe_metadata, archive_hash=archive_sha256,
                        git_commit=resolve_git_tag)
    original = read(recipe_path, String)
    try
        old = metadata(recipe_path)
        write(recipe_path, bump_version(original, requested; path=recipe_path))
        bumped = metadata(recipe_path)
        bumped.version == requested.version ||
            unsupported(recipe_path, "rewriting the version to $requested leaves the recipe at " *
                                     "$(bumped.version); its version is set by something else")
        [s.kind for s in bumped.sources] == [s.kind for s in old.sources] ||
            unsupported(recipe_path, "the recipe's sources depend on its version")

        text = read(recipe_path, String)
        hashes = Dict{String,String}()  # old => new
        resolved = Dict{Tuple{String,Vector{String},String},String}()
        for (before, after) in zip(old.sources, bumped.sources)
            after.hash == before.hash ||
                unsupported(recipe_path, "the hash of $(first(after.urls)) is computed from the version")
            if after.kind != "git" && after.urls == before.urls
                # The URL does not depend on the version; the content it points
                # at cannot have changed, so leave its hash alone.
                new_hash = before.hash
            else
                occursin("\"$(before.hash)\"", text) ||
                    unsupported(recipe_path, "the hash $(before.hash) is not a literal in the recipe " *
                                             "(it may come from an included file)")
                # A recipe may list the same download more than once (unpacking it per platform, say)
                new_hash = get!(resolved, (after.kind, after.urls, before.hash)) do
                    after.kind == "git" ?
                        git_commit(first(after.urls), before.hash, old.version, requested) :
                        archive_hash(after.urls)
                end
            end
            get!(hashes, before.hash, new_hash) == new_hash ||
                unsupported(recipe_path, "sources sharing the hash $(before.hash) no longer share one")
        end
        filter!(((before, after),) -> before != after, hashes)
        isempty(hashes) && decline("$(old.name): bumping to v$requested changed no source. " *
            "The version is likely baked into a source URL as a literal (e.g. \"…-$(old.version).tar.gz\") " *
            "rather than interpolated as \"…-\$(version).tar.gz\"; Urdarbrunnr only updates recipes " *
            "that compute their sources from the version.")

        for (before, after) in hashes
            text = replace(text, "\"$before\"" => "\"$after\"")
        end
        write(recipe_path, text)

        final = metadata(recipe_path)
        final.version == requested.version ||
            error("the updated $recipe_path reports version $(final.version), not $requested")
        expected = [get(hashes, s.hash, s.hash) for s in old.sources]
        [s.hash for s in final.sources] == expected ||
            error("the updated $recipe_path does not report the new source hashes")
        return (; name=old.name, old_version=old.version, new_version=requested.version)
    catch
        write(recipe_path, original)
        rethrow()
    end
end

unsupported(path, msg) = decline("$path: $msg (Urdarbrunnr only handles simple recipes)")
