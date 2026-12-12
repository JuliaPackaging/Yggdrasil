git(root, args...) = run(`git -C $root $(collect(args))`)
git_read(root, args...) = readchomp(`git -C $root $(collect(args))`)

"""
    recipe_project(root) -> String

The environment recipes get evaluated in: `\$URDARBRUNNR_RECIPE_PROJECT` if
set, and otherwise the very one Yggdrasil's CI builds them with
(`.ci/bb1_project` in the checkout at `root`), instantiated and checked to
load BinaryBuilder — so that a recipe failing to evaluate in it afterwards is
the recipe's own doing.
Using Yggdrasil's pinned BinaryBuilder means a recipe validates here exactly
when it would there; it is recorded for the Julia version named in its
manifest, which is the one Urdarbrunnr should be run with.
"""
function recipe_project(root::AbstractString)
    project = get(ENV, "URDARBRUNNR_RECIPE_PROJECT", joinpath(root, ".ci", "bb1_project"))
    isfile(joinpath(project, "Project.toml")) ||
        error("no environment to evaluate recipes in at $project; set URDARBRUNNR_RECIPE_PROJECT")
    run(addenv(`$(Base.julia_cmd()) --project=$project --startup-file=no -e "import Pkg; Pkg.instantiate(); using BinaryBuilder"`,
               "JULIA_LOAD_PATH" => nothing, "JULIA_PROJECT" => nothing))
    return project
end

"""
    find_recipe(root, name, [requested]) -> String

Locate the `build_tarballs.jl` of the recipe called `name` (with or without
a `_jll` suffix, matched case-insensitively) under `root`, or at the
directory `name` if it has a `/` in it (`Z/Zstd`); by name, it is found either directly
in its letter's directory (`Z/Zstd`) or grouped with its relatives one level
further down (`N/NodeJS/NodeJS_20`).

Recipes kept as one directory per release series (`O/OpenSSL/OpenSSL@3.5`)
are matched to the `requested` version: the series must be a prefix of it,
since moving to a new series takes a new recipe. Declines if the recipe
doesn't exist or cannot be told apart.
"""
function find_recipe(root::AbstractString, name::AbstractString,
                     requested::Union{RequestedVersion,Nothing}=nothing)
    # Always scan rather than probing an exact path: this both handles
    # case-insensitive matching and returns the on-disk casing of the path
    # even on case-insensitive filesystems.
    if occursin('/', name)
        # A recipe's directory, relative to `root`, names it exactly
        dir = strip(name, '/')
        occursin(r"^[A-Za-z0-9][A-Za-z0-9@+._-]*(/[A-Za-z0-9][A-Za-z0-9@+._-]*){1,2}$", dir) ||
            decline("`$name` is not the directory of a recipe")
        recipe = joinpath(root, dir, "build_tarballs.jl")
        isfile(recipe) || decline("there is no recipe at $dir")
        return recipe
    end
    name = chopsuffix(lowercase(strip(name)), "_jll")
    exact = String[]
    series = Pair{String,String}[]  # series => recipe
    function consider(dir)
        recipe = joinpath(dir, "build_tarballs.jl")
        isfile(recipe) || return
        base = lowercase(basename(dir))
        if base == name
            push!(exact, recipe)
        elseif startswith(base, name * "@")
            push!(series, chopprefix(base, name * "@") => recipe)
        end
    end
    subdirs(dir) = filter!(d -> isdir(d) && !startswith(basename(d), "."), readdir(dir; join=true))
    for shard in subdirs(root), dir in subdirs(shard)
        consider(dir)
        foreach(consider, subdirs(dir))
    end

    length(exact) == 1 && return only(exact)
    length(exact) > 1 && decline("multiple recipes match $name: $(join(exact, ", "))")
    isempty(series) && decline("no recipe named $name found under $root")
    available = join(sort!(["@" * first(s) for s in series]), ", ")
    requested === nothing &&
        decline("$name has a recipe per release series ($available); a version is needed to pick one")
    # The longest series that the requested version belongs to
    within(s) = startswith(requested.raw * ".", s * ".")
    matching = sort!(filter(within ∘ first, series); by=length ∘ first)
    isempty(matching) &&
        decline("$name has a recipe per release series ($available), none of which $requested " *
                "belongs to; a new series takes a new recipe")
    return last(last(matching))
end

"""
    check_same_series(recipe_path, current, requested)

Decline an update out of the release series that a recipe kept per series is
for (`OpenSSL@3.5`), or across major versions for a recipe whose name carries
its current major version (`Qt5Base`, `NodeJS_20`, `Soup3`): such a recipe is
dedicated to that major version, with the next one built by a sibling.
"""
function check_same_series(recipe_path::AbstractString, current::VersionNumber, requested::RequestedVersion)
    name, series... = split(basename(dirname(abspath(recipe_path))), '@'; limit=2)
    isempty(series) || startswith(requested.raw * ".", only(series) * ".") ||
        decline("$name@$(only(series)) is the recipe for the $(only(series)) series; " *
                "the requested $requested belongs to another, which takes a new recipe")
    requested.version.major == current.major && return
    any(m -> m.match == string(current.major), eachmatch(r"\d+", name)) || return
    decline("$name is the recipe for version $(current.major) (currently $current); " *
            "the requested $requested belongs to a different major version")
end

"The branch an update of the recipe at `recipe_path` is proposed from, unless another is asked for."
branch_name(recipe_path::AbstractString) =
    "urdarbrunnr/" * replace(lowercase(basename(dirname(abspath(recipe_path)))), r"[^a-z0-9._-]+" => "-")

"Whether a pull request `title` already proposes the `requested` version."
proposes(title::AbstractString, requested::RequestedVersion) =
    occursin(Regex("(?<![\\d.])v?\\Q$(requested.raw)\\E(?![\\d.]*\\d)"), title)

"""
    prepare_update(root, name, requested) -> (; name, old_version, new_version, recipe, patch)

Update the recipe for `name` in the Yggdrasil checkout at `root` to the
`requested` version (a [`RequestedVersion`](@ref), `VersionNumber`, or
string), and return the change as a `patch` of its `build_tarballs.jl`,
with the `recipe`'s directory relative to `root`. The checkout is left as
it was. Throws [`Declined`](@ref) when the update cannot be made
automatically.

This evaluates the recipe, which is arbitrary code, so it is meant to run
without credentials: whoever holds them applies the patch. The hash
resolvers are keyword arguments so tests can inject fakes.
"""
prepare_update(root::AbstractString, name::AbstractString, requested::Union{AbstractString,VersionNumber}; kw...) =
    prepare_update(root, name, RequestedVersion(requested); kw...)
function prepare_update(root::AbstractString, name::AbstractString, requested::RequestedVersion;
                        archive_hash=archive_sha256, git_commit=resolve_git_tag)
    root = abspath(root)
    recipe_path = find_recipe(root, name, requested)
    relative = relpath(recipe_path, root)
    original = read(recipe_path, String)
    current = version_spec(original; path=relative).current
    check_same_series(recipe_path, current, requested)
    # Decline what the recipe's text alone rules out before evaluating anything
    bump_version(original, requested; path=relative)

    @info "Updating $relative: $current → $requested"
    project = recipe_project(root)
    try
        update = update_recipe!(recipe_path, requested; metadata=path -> recipe_metadata(path; project),
                                archive_hash, git_commit)
        patch = git_read(root, "--no-pager", "diff", "--no-color", "--no-ext-diff", "--", relative) * "\n"
        return (; update..., recipe=dirname(relative), patch)
    finally
        write(recipe_path, original)
    end
end
