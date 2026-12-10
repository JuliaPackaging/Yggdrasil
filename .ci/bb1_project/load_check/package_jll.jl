# Packages the JLL of a BinaryBuilder (v1) project from the tarballs of its builds for the
# platforms with the given triplets, which the load-check agents of one platform can load,
# without deploying it anywhere, for `.ci/load_check/load_check.jl`.
#
#   julia package_jll.jl <meta.json> <products dir> <out dir> <triplet>...
#
# `<meta.json>` is what `build_tarballs.jl --meta-json` wrote, and `<products dir>` holds
# the tarballs of those builds.  Into `<out dir>` it writes
#
#   jll-depot/                        a depot from which Pkg installs the JLL next to
#                                     `General`, but without artifacts:
#     registries/YggdrasilLoadCheck/    a registry that holds only this JLL version
#     packages/<Name>_jll/<slug>/       the JLL, where Pkg looks for it
#     products/<Name>_jll.toml          the JLL's products, as `load_jlls.jl` reads them
#     jlls.txt                          `<Name>_jll@<version>`
#     artifacts.toml                    for each of the JLL's artifacts, by tree hash, the
#                                       tarball that holds it, as `<products dir>/<file>`
#
# The JLL is the one that registration would generate after a merge (see
# `../register_package.jl`), except that it only has the platforms above, and that its
# artifacts cannot be downloaded: the load check unpacks the tarballs of the builds into
# the depot instead, as Pkg would unpack them after downloading them.
#
# A recipe may call `build_tarballs()` several times, e.g. with other sources or
# dependencies for some platforms.  Registration then generates the JLL call by call, so
# that its `Project.toml` is that of the last call, and registers it with the dependencies
# of all calls; so does this.  It also fails where registration would: if the calls differ
# in their `julia_compat`, `lazy_artifacts` or `augment_platform_block`.

using BinaryBuilder, BinaryBuilderBase, Pkg, TOML
using Base: SHA1, UUID
using Base.BinaryPlatforms

# The build metadata that `build_tarballs.jl --meta-json` wrote, one JSON object per line:
# each object on its own, and all of them merged.
function read_meta(path::AbstractString)
    objs = [BinaryBuilder.JSON.parse(line; dicttype=Dict) for line in eachline(path) if !isempty(strip(line))]
    merged = BinaryBuilder.merge_json_objects(deepcopy(objs))
    BinaryBuilder.cleanup_merged_object!(merged)
    BinaryBuilder.cleanup_merged_object!.(objs)
    return objs, merged
end

# The `Project.toml` that BinaryBuilder writes, or registers, for the metadata `obj` of a
# call of `build_tarballs()`, or of all calls merged
function project_dict(name, build_version, obj)
    for key in ("julia_compat", "lazy_artifacts", "augment_platform_block")
        if get(obj, key, nothing) isa AbstractVector
            error("The calls of `build_tarballs()` differ in `$(key)`, which registration cannot handle: $(obj[key])")
        end
    end
    julia_compat = get(obj, "julia_compat", BinaryBuilder.DEFAULT_JULIA_VERSION_SPEC)
    augment_platform_block = get(obj, "augment_platform_block", "")
    return BinaryBuilder.build_project_dict(
        name, build_version,
        BinaryBuilderBase.AbstractDependency[d for d in obj["dependencies"] if BinaryBuilderBase.is_runtime_dependency(d)],
        julia_compat;
        jllwrappers_compat = BinaryBuilder.DEFAULT_JLLWRAPPERS_VERSION_SPEC,
        augment_platform_block,
        lazy_artifacts = get(obj, "lazy_artifacts", !isempty(augment_platform_block) && BinaryBuilder.minimum_compat(julia_compat) < v"1.7"),
    )
end

function generate_jll(objs, merged, products_dir::String, triplets)
    name = merged["name"]
    build_version = BinaryBuilder.get_next_wrapper_version(name, merged["version"])
    code_dir = joinpath(mktempdir(), "$(name)_jll")
    mkpath(code_dir)

    # A `build_tarballs.jl` may call `build_tarballs()` several times, e.g. with different
    # sources for different platforms; each call wrote one of `objs`.
    from_scratch = true
    for obj in objs
        platforms = filter(p -> triplet(p) in triplets, obj["platforms"])
        isempty(platforms) && continue
        julia_compat = get(obj, "julia_compat", BinaryBuilder.DEFAULT_JULIA_VERSION_SPEC)
        augment_platform_block = get(obj, "augment_platform_block", "")
        BinaryBuilder.rebuild_jll_package(
            name, build_version, obj["sources"], platforms, obj["products"],
            filter(BinaryBuilderBase.is_runtime_dependency, obj["dependencies"]),
            products_dir,
            # Where the tarballs would be uploaded to
            "https://load-check.invalid/$(name)_jll";
            code_dir,
            verbose = true,
            julia_compat,
            augment_platform_block,
            lazy_artifacts = get(obj, "lazy_artifacts", !isempty(augment_platform_block) && BinaryBuilder.minimum_compat(julia_compat) < v"1.7"),
            init_block = get(obj, "init_block", ""),
            toplevel_block = get(obj, "toplevel_block", ""),
            from_scratch,
        )
        from_scratch = false
    end
    from_scratch && error("$(name) has no build for $(join(triplets, ", "))")

    # The last call wrote the `Project.toml`, whether or not it has a platform to check
    open(joinpath(code_dir, "Project.toml"), "w") do io
        TOML.print(io, project_dict(name, build_version, last(objs)))
    end
    return code_dir
end

# The version ranges of a `[compat]` entry, as a registry's `Compat.toml` spells them
function registry_ranges(compat::AbstractString)
    # Pkg prints `1.6.0 - 1`, registries hold `1.6.0-1`
    ranges = replace.(string.(Pkg.Types.semver_spec(compat).ranges), " " => "")
    return length(ranges) == 1 ? only(ranges) : ranges
end

# A registry that holds only the JLL whose tree hash is `tree_hash`, registered with
# `project`
function write_registry(registry_dir::String, project::Dict, tree_hash::String)
    name, uuid = project["name"], project["uuid"]
    version = VersionNumber(project["version"])
    # Registries key dependencies and compat by version ranges, which ignore build numbers
    range = "$(version.major).$(version.minor).$(version.patch)"
    write_toml(path, data) = (mkpath(dirname(path)); open(io -> TOML.print(io, data), path, "w"))

    write_toml(joinpath(registry_dir, "Registry.toml"), Dict(
        "name" => basename(registry_dir),
        "uuid" => "5a1c0c4b-8d0e-4c5e-9d58-0f6a1c7e2b11",
        "repo" => "https://load-check.invalid/$(basename(registry_dir)).git",
        "packages" => Dict(uuid => Dict("name" => name, "path" => name)),
    ))
    package_dir = joinpath(registry_dir, name)
    write_toml(joinpath(package_dir, "Package.toml"), Dict(
        "name" => name,
        "uuid" => uuid,
        "repo" => "https://load-check.invalid/$(name).jl.git",
    ))
    write_toml(joinpath(package_dir, "Versions.toml"), Dict(
        string(version) => Dict("git-tree-sha1" => tree_hash),
    ))
    write_toml(joinpath(package_dir, "Deps.toml"), Dict(range => project["deps"]))
    write_toml(joinpath(package_dir, "Compat.toml"), Dict(
        range => Dict(dep => registry_ranges(compat) for (dep, compat) in project["compat"]),
    ))
end

# The products of the JLL, in the form of the `JLL.toml` of a BinaryBuilder2 JLL
function products_toml(objs)
    product_type(::LibraryProduct) = "library"
    product_type(::ExecutableProduct) = "executable"
    product_type(::FrameworkProduct) = "framework"
    product_type(::Product) = "file"
    builds = map(objs) do obj
        products = map(obj["products"]) do p
            Dict{String,Any}(
                "name" => string(BinaryBuilderBase.variable_name(p)),
                "type" => product_type(p),
                "dont_dlopen" => p isa LibraryProduct && p.dont_dlopen,
            )
        end
        return Dict("products" => products)
    end
    return Dict("builds" => builds)
end

# The tarball in `products_dir` that holds each artifact of the JLL, by tree hash
function artifact_tarballs(code_dir::String, products_dir::String)
    tarballs = Dict{String,String}()
    for (_, entries) in TOML.parsefile(joinpath(code_dir, "Artifacts.toml"))
        for entry in (entries isa AbstractVector ? entries : [entries])
            tarball = basename(only(entry["download"])["url"])
            isfile(joinpath(products_dir, tarball)) || error("$(tarball) is not in $(products_dir)")
            tarballs[entry["git-tree-sha1"]] = "$(rstrip(products_dir, '/'))/$(tarball)"
        end
    end
    return tarballs
end

function main(meta_path, products_dir, out_dir, triplets...)
    objs, merged = read_meta(meta_path)
    code_dir = generate_jll(objs, merged, abspath(products_dir), triplets)
    build_version = VersionNumber(TOML.parsefile(joinpath(code_dir, "Project.toml"))["version"])
    registered_project = project_dict(merged["name"], build_version, merged)

    project = TOML.parsefile(joinpath(code_dir, "Project.toml"))
    name, version = project["name"], project["version"]
    tree_hash = bytes2hex(Pkg.GitTools.tree_hash(code_dir))
    slug = Base.version_slug(UUID(project["uuid"]), SHA1(tree_hash))

    depot = joinpath(out_dir, "jll-depot")
    mkpath(joinpath(depot, "packages", name))
    cp(code_dir, joinpath(depot, "packages", name, slug))
    write_registry(joinpath(depot, "registries", "YggdrasilLoadCheck"), registered_project, tree_hash)
    mkpath(joinpath(depot, "products"))
    open(io -> TOML.print(io, products_toml(objs)), joinpath(depot, "products", "$(name).toml"), "w")
    write(joinpath(depot, "jlls.txt"), "$(name)@$(version)\n")
    open(io -> TOML.print(io, artifact_tarballs(code_dir, products_dir)), joinpath(depot, "artifacts.toml"), "w")
    @info("Packaged $(name) v$(version)", tree_hash)
end

main(ARGS...)
