# Exports the JLLs registered in a local BinaryBuilder2 universe, which deployed nothing,
# into a directory `out_dir` that holds
#
#   jll-depot/                        a depot from which any Julia from v1.3 on installs
#                                     the JLLs next to `General`, but without artifacts:
#     registries/<registry>/            the universe's registry of the JLLs, without git history
#     packages/<Name>/<slug>/           each registered JLL version, where Pkg looks for it
#     jlls.txt                          `Name_jll@version` of each JLL version, in
#                                       registration order
#   jll-artifacts/<hash>.tar.gz       the contents of each artifact of each JLL version
#                                     that a load-check agent may install (see
#                                     `loadable_artifact()`)
#
# The load check unpacks into the depot only the artifacts that the Pkg of its Julia
# selects, so that it neither downloads nor unpacks the artifacts of other platforms, e.g.
# those of a compiler for each of its targets.
#
# Registering a new version of a JLL replaces the git history of its repository in the
# universe, so `export_jll_versions!()` must run after each registration; it adds the JLL
# versions of the universe's registry that the depot does not hold yet.  Afterwards,
# `export_registries!()` adds the registry.

import TOML
using Base: SHA1, UUID

const GENERAL_UUID = "23338594-aafe-5451-b93e-139f81909106"

# The universe's own registries, which hold the JLLs that it registered
function registry_dirs(universe_depot::String)
    registries = joinpath(universe_depot, "registries")
    return filter(joinpath.(registries, readdir(registries))) do dir
        registry_toml = joinpath(dir, "Registry.toml")
        return isfile(registry_toml) && TOML.parsefile(registry_toml)["uuid"] != GENERAL_UUID
    end
end

# Whether a load-check agent (x86_64 Linux, glibc; see `LOAD_CHECK_PLATFORM` in
# `scheduler.jl`) may install the artifact of this `Artifacts.toml` entry: a non-lazy one
# (Pkg does not install lazy ones, such as the build logs) that is platform-independent
# or whose base platform has the agent's architecture, OS and libc.
function loadable_artifact(entry::Dict)
    get(entry, "lazy", false) && return false
    haskey(entry, "os") || return true
    return get(entry, "arch", nothing) == "x86_64" && entry["os"] == "linux" &&
           get(entry, "libc", "glibc") == "glibc"
end

function artifact_tree_hashes(artifacts_toml::String)
    hashes = Set{String}()
    isfile(artifacts_toml) || return hashes
    for (_, entries) in TOML.parsefile(artifacts_toml)
        for entry in (entries isa AbstractVector ? entries : [entries])
            loadable_artifact(entry) && push!(hashes, entry["git-tree-sha1"])
        end
    end
    return hashes
end

function find_artifact(universe_depot::String, hash::String)
    for depot in [universe_depot; DEPOT_PATH]
        path = joinpath(depot, "artifacts", hash)
        isdir(path) && return realpath(path)
    end
    error("artifact $(hash) is not in the universe")
end

# `pigz` compresses on every core, into the same format as `gzip`
const GZIP = Sys.which("pigz") === nothing ? `gzip` : `pigz`

# Packs the contents of the artifact directory `dir` into the gzipped tarball `tarball`,
# keeping its hard links (e.g. a compiler's driver under several names)
function pack_artifact(dir::String, tarball::String)
    run(pipeline(`tar -cf - -C $(dir) .`, GZIP, tarball))
end

function export_jll_versions!(universe_depot::String, out_dir::String)
    out_depot = joinpath(out_dir, "jll-depot")
    for registry in registry_dirs(universe_depot)
        for (uuid, entry) in TOML.parsefile(joinpath(registry, "Registry.toml"))["packages"]
            name = entry["name"]
            versions = TOML.parsefile(joinpath(registry, entry["path"], "Versions.toml"))
            for version in sort(collect(keys(versions)); by=VersionNumber)
                tree_hash = versions[version]["git-tree-sha1"]
                slug = Base.version_slug(UUID(uuid), SHA1(tree_hash))
                dest = joinpath(out_depot, "packages", name, slug)
                isdir(dest) && continue

                repo = joinpath(universe_depot, "dev", name)
                if !success(`git -C $(repo) cat-file -e $(tree_hash)`)
                    error("$(name) v$(version) (tree $(tree_hash)) is no longer in $(repo)")
                end
                mkpath(dest)
                run(pipeline(`git -C $(repo) archive --format=tar $(tree_hash)`, `tar -x -C $(dest)`))

                hashes = artifact_tree_hashes(joinpath(dest, "Artifacts.toml"))
                mkpath(joinpath(out_dir, "jll-artifacts"))
                for hash in hashes
                    tarball = joinpath(out_dir, "jll-artifacts", "$(hash).tar.gz")
                    isfile(tarball) || pack_artifact(find_artifact(universe_depot, hash), tarball)
                end
                open(io -> println(io, "$(name)@$(version)"), joinpath(out_depot, "jlls.txt"), "a")
                @info("Exported $(name) v$(version)", artifacts=length(hashes))
            end
        end
    end
end

function export_registries!(universe_depot::String, out_dir::String)
    for registry in registry_dirs(universe_depot)
        dest = joinpath(out_dir, "jll-depot", "registries", basename(registry))
        rm(dest; force=true, recursive=true)
        mkpath(dirname(dest))
        cp(registry, dest)
        rm(joinpath(dest, ".git"); force=true, recursive=true)
    end
end
