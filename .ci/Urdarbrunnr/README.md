# Urdarbrunnr

The well at the roots of Yggdrasil: tooling behind the [Update recipe](../../.github/workflows/update_recipe.yml) workflow, which updates recipes that are simple to update to a new upstream version. Dispatch the workflow with the recipe's name and the new version, and it opens a pull request that changes the version and the hashes of the sources that follow from it, or says why it could not.

This used to live in [JuliaPackaging/Urdarbrunnr.jl](https://github.com/JuliaPackaging/Urdarbrunnr.jl), proposing its updates from a bot's fork.

## How a recipe is updated

Urdarbrunnr does not try to understand how a `build_tarballs.jl` turns its version into sources. It asks the recipe, by running it with BinaryBuilder's `--meta-json` in Yggdrasil's own build environment (`.ci/bb1_project`):

1. Evaluate the recipe as it stands to learn its sources.
2. Rewrite the version in the recipe's text and evaluate it again to learn where the sources of the new version come from.
3. Download each source that moved and replace its hash; for a `GitSource`, find the new version's tag by the naming scheme of the tag the recipe currently builds.
4. Evaluate the result once more to check it reports the new version and hashes.

The recipe's text is only edited in two ways: the version, and the hashes. The version must be a literal, written as any of

```julia
version = v"1.5.6"

version_string = "2.41"                 # for versions like upstream's 2.41
version = VersionNumber(version_string)

upstream_version = "1.2.15.3"           # for versions with more to them
version = v"1.2.15"                     # than a VersionNumber holds
```

and each hash must be a literal in the recipe itself. How the URLs are put together (interpolation, helper variables, mirror lists) does not matter. Recipes are named by their directory (`Z/Zstd`), or found by name in their letter's directory (`Z/Zstd`) or one level further down (`N/NodeJS/NodeJS_20`), and a recipe kept per release series (`O/OpenSSL/OpenSSL@3.5`) is picked by the requested version.

## Outcomes

| Outcome | Workflow run | |
|---|---|---|
| Proposed | succeeds | The update was pushed to a branch, and a pull request was opened, or the one already open from the branch was moved to the new version |
| Already proposed | succeeds | The pull request for this version is already open; nothing is done |
| Declined | succeeds, with a warning | The update needs a person; the run's summary says why, and the `propose` job is skipped |
| Failed | fails | Something is broken here: the build environment, pushing, or talking to GitHub |

An update is declined, rather than attempted wrongly, when:

* there is no such recipe, or it is already at (or past) the requested version;
* the requested version is not a version number (a commit hash, say) or is a pre-release (`1.2.3-rc1`), or the recipe has nowhere to write it in full;
* the recipe is dedicated to another major version (`Qt5Base` will not become Qt 6) or release series (`OpenSSL@3.0` will not become 3.5);
* the recipe does not evaluate, before or after its version is rewritten;
* the version is computed, set in an included file, or baked into a URL as a literal, so that bumping it moves no source;
* a hash is not a literal in the recipe;
* upstream does not serve the new version's source from the recipe's URL, or has no tag for it in the current tag's naming scheme.

## Two jobs

Working out an update means evaluating the recipe, which is arbitrary code, and downloading what it names. Pushing the result takes credentials. The workflow keeps the two apart:

1. `prepare` has read access only. It runs [`bin/prepare.jl`](bin/prepare.jl), which leaves the checkout alone and uploads an artifact with `result.json` (the outcome) and `update.patch`.
2. `propose` may push and open pull requests, and runs nothing of the recipe's. [`bin/propose.sh`](bin/propose.sh) trusts nothing that `prepare` hands it: the patch may only change the text of the `build_tarballs.jl` of the recipe that was asked for, to the version that was asked for, and the names it uses in the commit and the pull request are checked before use. On the recipe's own branch, it replaces neither a newer update nor anyone else's commits.

Both jobs take Urdarbrunnr from the workflow's own commit, and the recipes from a commit of master ([`bin/base.sh`](bin/base.sh)), so the only code `prepare` runs is a recipe that has been reviewed. The worst that it, or a source it downloads, can do is to propose a wrong change to itself, on a branch that still goes through the builds and review.

## Use by automation

By default the update goes to the recipe's own branch, `urdarbrunnr/<recipe>`, which a newer update overwrites, and a pull request is opened from it. A caller that manages its own pull requests can instead pass

* `branch`: a branch that does not exist yet, to receive the commit;
* `base`: the commit of master to update the recipe at, which becomes the parent of the update, instead of master's tip;
* `open-pr: false`: to only push;
* `commit-trailer`: a `Key: value` line to recognise the commit by;
* `context`: a reference for the pull request's body, such as an issue's URL.

The run's name ends in ` on <branch>`, which tells a caller's run apart from others, and the `update` artifact's `result.json` gives the outcome: `{"status": "proposed", "name", "recipe", "old_version", "new_version"}` or `{"status": "declined", "reason"}`.

## Locally

```
julia --project=.ci/Urdarbrunnr .ci/Urdarbrunnr/bin/prepare.jl <recipe> <new-version> <output-directory> [<checkout>]
```

prints the patch without changing the checkout (by default, this one). It evaluates recipes in `.ci/bb1_project`, so use the Julia version of that environment's manifest. The tests need neither BinaryBuilder nor the network:

```
julia --project=.ci/Urdarbrunnr -e 'using Pkg; Pkg.test()'
bash .ci/Urdarbrunnr/test/propose.sh
```
