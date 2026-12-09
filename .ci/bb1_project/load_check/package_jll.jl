# Packages the JLL of a BinaryBuilder (v1) project from the tarballs of the builds that the
# load-check agents of some platforms can load (see `load_check_platform()`), without
# deploying it anywhere, for `.ci/load_check/load_check.jl`.
#
#   julia package_jll.jl <meta.json> <products dir> <out dir> <load-check platform>...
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
#   jll-artifacts/<hash>.tar.gz       the contents of each of the JLL's artifacts
#
# The JLL is the one that registration would generate after a merge (see
# `../register_package.jl`), except that it only has the platforms above, and that its
# artifacts cannot be downloaded: the load check unpacks them into the depot instead.

using TOML
using Base: SHA1, UUID
include(joinpath(@__DIR__, "utils.jl"))

function generate_jll(objs, merged, products_dir::String, check_platforms)
    name = merged["name"]
    build_version = BinaryBuilder.get_next_wrapper_version(name, merged["version"])
    code_dir = joinpath(mktempdir(), "$(name)_jll")
    mkpath(code_dir)

    # A `build_tarballs.jl` may call `build_tarballs()` several times, e.g. with different
    # sources for different platforms; each call wrote one of `objs`.
    from_scratch = true
    for obj in objs
        platforms = filter(p -> load_check_platform(p) in check_platforms, obj["platforms"])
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
    from_scratch && error("$(name) has no build for $(join(check_platforms, ", "))")
    return code_dir
end

# The version ranges of a `[compat]` entry, as a registry's `Compat.toml` spells them
function registry_ranges(compat::AbstractString)
    # Pkg prints `1.6.0 - 1`, registries hold `1.6.0-1`
    ranges = replace.(string.(Pkg.Types.semver_spec(compat).ranges), " " => "")
    return length(ranges) == 1 ? only(ranges) : ranges
end

# A registry that holds only the JLL in `code_dir`, whose tree hash is `tree_hash`
function write_registry(registry_dir::String, code_dir::String, tree_hash::String)
    project = TOML.parsefile(joinpath(code_dir, "Project.toml"))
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

# Packs the contents of each artifact of the JLL into `<artifacts_dir>/<hash>.tar.gz`,
# from its tarball in `products_dir`
function export_artifacts(code_dir::String, products_dir::String, artifacts_dir::String)
    mkpath(artifacts_dir)
    for (_, entries) in TOML.parsefile(joinpath(code_dir, "Artifacts.toml"))
        for entry in (entries isa AbstractVector ? entries : [entries])
            dest = joinpath(artifacts_dir, "$(entry["git-tree-sha1"]).tar.gz")
            isfile(dest) && continue
            tarball = joinpath(products_dir, basename(only(entry["download"])["url"]))
            if endswith(tarball, ".tar.gz")
                cp(tarball, dest)
            else
                mktempdir() do dir
                    BinaryBuilderBase.unpack(tarball, dir)
                    run(`tar -czf $(dest) -C $(dir) .`)
                    Base.Filesystem.prepare_for_deletion(dir)
                end
            end
        end
    end
end

function main(meta_path, products_dir, out_dir, check_platforms...)
    objs, merged = read_meta(meta_path)
    code_dir = generate_jll(objs, merged, abspath(products_dir), check_platforms)

    project = TOML.parsefile(joinpath(code_dir, "Project.toml"))
    name, version = project["name"], project["version"]
    tree_hash = bytes2hex(Pkg.GitTools.tree_hash(code_dir))
    slug = Base.version_slug(UUID(project["uuid"]), SHA1(tree_hash))

    depot = joinpath(out_dir, "jll-depot")
    mkpath(joinpath(depot, "packages", name))
    cp(code_dir, joinpath(depot, "packages", name, slug))
    write_registry(joinpath(depot, "registries", "YggdrasilLoadCheck"), code_dir, tree_hash)
    mkpath(joinpath(depot, "products"))
    open(io -> TOML.print(io, products_toml(objs)), joinpath(depot, "products", "$(name).toml"), "w")
    write(joinpath(depot, "jlls.txt"), "$(name)@$(version)\n")
    export_artifacts(code_dir, abspath(products_dir), joinpath(out_dir, "jll-artifacts"))
    @info("Packaged $(name) v$(version)", tree_hash)
end

main(ARGS...)
