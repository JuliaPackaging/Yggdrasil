"""
    Urdarbrunnr

The well at the roots of Yggdrasil.

Tools for automated pull requests that update simple
`build_tarballs.jl` recipes to new upstream versions. The scope is
deliberately narrow: recipes whose version is a literal (`version = v"..."`,
or a version string that `version` is computed from) and whose sources
follow from it with literal hashes. Rather than guessing how a recipe turns
its version into source URLs, the recipe itself is asked — by running it
with BinaryBuilder's `--meta-json` — before and after the version is bumped.

Anything an update cannot be derived for (computed versions, a version baked
into a URL, a tag naming scheme that cannot be inferred, a release that does
not exist, ...) is [`Declined`](@ref) with an explanation rather than
updated wrongly; any other exception is a genuine failure.
"""
module Urdarbrunnr

using Downloads: Downloads
using JSON: JSON
using SHA: sha256

export Declined, RequestedVersion, RecipeMetadata, SourceRef,
       find_recipe, bump_version, recipe_metadata, update_recipe!,
       archive_sha256, resolve_git_tag, prepare_update

include("versions.jl")
include("recipe.jl")
include("sources.jl")
include("update.jl")

end # module
