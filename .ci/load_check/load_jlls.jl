# Installs and loads JLLs on the running Julia, which may be any version from v1.0 on, so
# this script only uses the standard library.  It expects a fresh `JULIA_DEPOT_PATH` whose
# registries hold the JLLs; `General` is added unless the depot already holds it.
#
#   julia load_jlls.jl [--oldest-julia-only] <Name_jll>@<version>...
#   julia load_jlls.jl --list-artifacts
#
# With `--list-artifacts`, it only prints the tree hash of each artifact that the running
# Julia's Pkg installs with the JLL versions in the depot's `packages` directory, one per
# line, so that only those need to be put into the depot.  These include the lazy
# artifacts with a JLL's binaries (see `lazy_main_artifacts()`).
#
# With `--oldest-julia-only`, it skips the JLLs whose `julia` compat allows an older Julia
# than the running one (counting from v1.3), reading it from each JLL version in the
# depot's `packages` directory, where `export_depot.jl` put it.
#
# The JLLs are those of BinaryBuilder2, whose `JLL.toml` lists their products, or those of
# BinaryBuilder (v1), whose products the depot lists in `products/<Name_jll>.toml` (see
# `.ci/bb1_project/load_check/package_jll.jl`).
#
# For each JLL it:
#  1. adds exactly that version to a fresh environment, failing if it cannot be resolved,
#  2. fails if Pkg ignored or overrode one of its `[compat]` entries, as it does for
#     standard libraries that the running Julia ships at another version,
#  3. loads it with `using`, which runs its `__init__()` (and so loads its libraries), and
#  4. `dlopen()`s each of its library products with `RTLD_NOW` (the product itself, not
#     its path, so that the libraries of its dependencies load first), and checks that its
#     executable and file products exist.
# A JLL that has no build for the platform that its own platform augmentation selects (e.g.
# a CUDA version, on an agent without a GPU) cannot be checked beyond step 3.
# JLLs that the running Julia ships as standard libraries are skipped: Pkg installs the
# bundled version instead of the requested one.
# Each JLL is checked in its own Julia process, since a process can load only one version
# of a package.  Every JLL is checked even if an earlier one failed; the exit code is the
# number of failures.

import Pkg, Libdl
using Logging
using Pkg: PackageSpec
const TOML = Pkg.TOML

oldest_julia_only = "--oldest-julia-only" in ARGS
list_artifacts = "--list-artifacts" in ARGS
# Internal: check the one JLL given, in this process
single = "--single" in ARGS
jlls = Tuple{String,VersionNumber}[]
for arg in filter(a -> !startswith(a, "--"), ARGS)
    name, version = split(arg, "@")
    push!(jlls, (String(name), VersionNumber(version)))
end

# The oldest Julia version that the `julia` compat specifier allows, but at least v1.3, as
# `oldest_julia()` in `.buildkite/generator.jl` computes it to schedule this check.
function oldest_julia(julia_compat::AbstractString)
    spec = Pkg.Types.semver_spec(julia_compat)
    return max(minimum(VersionNumber(r.lower.t...) for r in spec.ranges), v"1.3")
end

function is_oldest_julia(name::String, version::VersionNumber)
    package_dir = joinpath(first(DEPOT_PATH), "packages", name)
    projects = [TOML.parsefile(joinpath(package_dir, slug, "Project.toml")) for slug in readdir(package_dir)]
    project = projects[findfirst(p -> VersionNumber(p["version"]) == version, projects)]
    oldest = oldest_julia(get(get(project, "compat", Dict()), "julia", "1"))
    return (oldest.major, oldest.minor) == (VERSION.major, VERSION.minor)
end

# Records every log message, at every level, while forwarding the ones a
# `ConsoleLogger` would show, so the Pkg output still appears in the CI log.
struct RecordingLogger <: AbstractLogger
    records::Vector{Any}
    console::AbstractLogger
end
Logging.min_enabled_level(::RecordingLogger) = Logging.Debug
Logging.shouldlog(::RecordingLogger, args...) = true
Logging.catch_exceptions(::RecordingLogger) = true
function Logging.handle_message(l::RecordingLogger, level, message, _module, group, id, file, line; kwargs...)
    push!(l.records, (level=level, message=string(message), _module=_module, kwargs=kwargs))
    if level >= Logging.Info
        Logging.handle_message(l.console, level, message, _module, group, id, file, line; kwargs...)
    end
end

# Log messages in which Pkg says it disregarded a `[compat]` entry of a project file, or
# of a package version that ended up installed.  While resolving, Pkg reports the latter
# for every version of every package it considers, so the others are dropped.
function ignored_compat_messages(records, installed::Dict{String,Any})
    function relevant(r)
        occursin(r"ignoring incompatible (stdlib )?compat"i, r.message) || return false
        kwargs = Dict(r.kwargs)
        haskey(kwargs, :package) || return true
        return string(get(installed, string(kwargs[:package]), nothing)) == string(get(kwargs, :version, ""))
    end
    return filter(relevant, records)
end

# The installed version of each package in the manifest of environment `env`, by name.
function installed_versions(env::String)
    manifest = TOML.parsefile(joinpath(env, "Manifest.toml"))
    # From manifest format v2.0 on, the packages are under `deps`
    packages = haskey(manifest, "manifest_format") ? manifest["deps"] : manifest
    return Dict{String,Any}(name => get(first(entries), "version", nothing) for (name, entries) in packages)
end

function host_triplet()
    if isdefined(Base, :BinaryPlatforms)
        return Base.BinaryPlatforms.triplet(Base.BinaryPlatforms.HostPlatform())
    end
    return Pkg.BinaryPlatforms.triplet(Pkg.BinaryPlatforms.platform_key_abi())
end

function project_toml(pkgid::Base.PkgId)
    entry = Base.locate_package(pkgid)
    entry === nothing && return nothing
    for candidate in (joinpath(dirname(dirname(entry)), "Project.toml"),
                      joinpath(dirname(dirname(entry)), "JuliaProject.toml"))
        isfile(candidate) && return TOML.parsefile(candidate)
    end
    return nothing
end

# The `[compat]` entries of `project` that the loaded version of the dependency violates.
function violated_compat(project::Dict)
    violations = String[]
    deps = get(project, "deps", Dict())
    for (name, spec) in get(project, "compat", Dict())
        name == "julia" && continue
        if !haskey(deps, name)
            continue
        end
        dep_project = project_toml(Base.PkgId(Base.UUID(deps[name]), name))
        dep_version = dep_project === nothing ? nothing : get(dep_project, "version", nothing)
        if dep_version === nothing && isdir(joinpath(Sys.STDLIB, name))
            # Older Julia versions ship standard libraries without a version, which Pkg
            # takes to satisfy any compat
            continue
        elseif dep_version === nothing
            push!(violations, "$(name): cannot determine the installed version (compat \"$(spec)\")")
        elseif !(VersionNumber(dep_version) in Pkg.Types.semver_spec(spec))
            push!(violations, "$(name) v$(dep_version) does not satisfy compat \"$(spec)\"")
        end
    end
    return violations
end

# The products of the JLL's build that its wrapper selected for this platform.
function check_products(mod::Module, pkgdir::String, jll_toml::Dict)
    problems = String[]
    if isdefined(mod, :is_available) && !Base.invokelatest(getfield(mod, :is_available))
        if isfile(joinpath(pkgdir, ".pkg", "platform_augmentation.jl"))
            # Which build it needs is up to tags that only the JLL knows how to set
            println("    no build for this platform as the JLL augments it; its products are not checked")
        else
            # It installs and loads, as General's AutoMerge checks, but is of no use here
            push!(problems, "no build for this platform ($(host_triplet())), although the JLL's " *
                "`julia` compat allows Julia v$(VERSION.major).$(VERSION.minor): build for it (e.g. for its " *
                "libgfortran version), or raise `julia_compat` to the oldest Julia with a build")
        end
        return problems, 0
    end
    num_checked = 0
    seen = Set{String}()
    for build in get(jll_toml, "builds", []), product in get(build, "products", [])
        name = product["name"]
        path_var = Symbol(name, "_path")
        (name in seen || !isdefined(mod, path_var)) && continue
        push!(seen, name)
        path = getfield(mod, path_var)
        num_checked += 1
        if product["type"] == "library"
            if get(product, "dont_dlopen", false)
                isfile(path) || push!(problems, "library $(name): $(path) does not exist")
                continue
            end
            # `dlopen()` the product rather than its path: on Julia v1.11 and later it is a
            # `LazyLibrary` that loads the libraries of the JLL's dependencies first, and
            # before that a `String` naming a library that `__init__()` already loaded
            # after them.  The `LazyLibrary`'s path needs methods that the JLL's wrapper
            # package defined after this function was compiled, hence `invokelatest`.
            lib = getfield(mod, Symbol(name))
            err = try
                Base.invokelatest(Libdl.dlopen, lib, Libdl.RTLD_NOW)
                ""
            catch e
                sprint(showerror, e)
            end
            isempty(err) || push!(problems, "library $(name): dlopen($(path), RTLD_NOW) failed: $(err)")
        elseif !ispath(path)
            push!(problems, "$(product["type"]) $(name): $(path) does not exist")
        elseif product["type"] == "executable" && Sys.islinux()
            # Executables cannot be `dlopen()`'ed, so let the dynamic loader resolve
            # their libraries in the environment that the JLL runs them in.
            exe = getfield(mod, Symbol(name))
            # `ldd` reports the libraries it cannot find on its standard output
            ldd(cmd) = read(pipeline(ignorestatus(cmd); stderr=devnull), String)
            out = if Base.invokelatest(hasmethod, exe, Tuple{})
                cmd = Base.invokelatest(exe)
                ldd(Cmd(`ldd $(path)`; env=cmd.env))
            else
                # Before Julia v1.6, a JLL only runs its executables in a `do` block,
                # which sets that environment for the duration of the block
                Base.invokelatest(exe) do exe_path
                    ldd(`ldd $(exe_path)`)
                end
            end
            missing_libs = filter(l -> occursin("not found", l), split(out, "\n"))
            if !isempty(missing_libs)
                push!(problems, "executable $(name): the dynamic loader cannot satisfy $(path):\n        " * join(strip.(missing_libs), "\n        "))
            end
        end
    end
    return problems, num_checked
end

function check_jll(name::String, version::VersionNumber)
    problems = String[]
    env = mktempdir()
    Pkg.activate(env)
    logger = RecordingLogger(Any[], ConsoleLogger(stderr))

    println("--- [$(VERSION)] $(name) v$(version): resolving")
    try
        with_logger(logger) do
            Pkg.add(PackageSpec(; name=name, version=version))
        end
    catch e
        push!(problems, "cannot be installed: $(sprint(showerror, e))")
        return problems
    end
    for r in ignored_compat_messages(logger.records, installed_versions(env))
        push!(problems, "Pkg ignored a compat entry: $(r.message) $(join(["$(k)=$(v)" for (k, v) in r.kwargs], " "))")
    end

    uuid = Base.UUID(TOML.parsefile(joinpath(env, "Project.toml"))["deps"][name])
    pkgid = Base.PkgId(uuid, name)
    project = project_toml(pkgid)
    if project === nothing || VersionNumber(project["version"]) != version
        push!(problems, "installed version $(project === nothing ? "?" : project["version"]) is not v$(version)")
    end

    println("--- [$(VERSION)] $(name) v$(version): loading")
    mod = try
        Base.require(pkgid)
    catch e
        push!(problems, "`using $(name)` failed: $(sprint(showerror, e))")
        return problems
    end
    project === nothing || append!(problems, violated_compat(project))

    pkgdir = dirname(dirname(Base.locate_package(pkgid)))
    jll_toml_paths = filter(isfile, [joinpath(pkgdir, "JLL.toml"),
                                     joinpath(first(DEPOT_PATH), "products", "$(name).toml")])
    if !isempty(jll_toml_paths)
        product_problems, num_checked = check_products(mod, pkgdir, TOML.parsefile(first(jll_toml_paths)))
        append!(problems, product_problems)
        println("    checked $(num_checked) product(s)")
    end
    return problems
end

# The tree hashes of the lazy artifacts that hold the binaries of the JLL in `package_dir`
# (those named after it, e.g. `Foo` in `Foo_jll`), for every platform.  A BinaryBuilder
# (v1) JLL has lazy artifacts if its recipe asks for them, or if it augments its platform
# and its `julia` compat allows a Julia older than v1.7.  Pkg only installs them where it
# runs the JLL's platform augmentation (from Julia v1.7 on); otherwise the JLL downloads
# the one for its platform when it is loaded.  The JLL under test was not uploaded
# anywhere, so the depot must already hold whichever one that is.
function lazy_main_artifacts(package_dir::String)
    artifacts_toml = joinpath(package_dir, "Artifacts.toml")
    isfile(artifacts_toml) || return String[]
    artifact_dict = TOML.parsefile(artifacts_toml)
    jll_name = TOML.parsefile(joinpath(package_dir, "Project.toml"))["name"]
    main_name = endswith(jll_name, "_jll") ? jll_name[1:end-4] : jll_name
    entries = get(artifact_dict, main_name, [])
    entries isa AbstractVector || (entries = [entries])
    return String[e["git-tree-sha1"] for e in entries if get(e, "lazy", false)]
end

# The tree hashes of the artifacts that Pkg installs on the running Julia with the package
# version in `package_dir`, selected as `Pkg.add()` selects them, and the
# `lazy_main_artifacts()`
function installed_artifacts(package_dir::String)
    hashes = lazy_main_artifacts(package_dir)
    if isdefined(Pkg.Operations, :collect_artifacts)
        for (_, metas) in Pkg.Operations.collect_artifacts(package_dir), meta in values(metas)
            push!(hashes, meta["git-tree-sha1"])
        end
        return unique(hashes)
    end
    # Before Julia v1.7, as `Pkg.Artifacts.ensure_all_artifacts_installed()` does
    for file in Pkg.Artifacts.artifact_names
        artifacts_toml = joinpath(package_dir, file)
        isfile(artifacts_toml) || continue
        artifact_dict = TOML.parsefile(artifacts_toml)
        for name in keys(artifact_dict)
            meta = Pkg.Artifacts.artifact_meta(name, artifact_dict, artifacts_toml)
            (meta === nothing || get(meta, "lazy", false)) && continue
            push!(hashes, meta["git-tree-sha1"])
        end
        break
    end
    return unique(hashes)
end

if list_artifacts
    packages = joinpath(first(DEPOT_PATH), "packages")
    hashes = String[]
    for name in readdir(packages), slug in readdir(joinpath(packages, name))
        # When Pkg cannot select the artifacts, e.g. because it cannot parse a platform,
        # installing the JLL fails the same way in its check
        try
            append!(hashes, installed_artifacts(joinpath(packages, name, slug)))
        catch e
            @warn("Cannot select the artifacts of $(name) ($(slug))", exception=e)
        end
    end
    foreach(println, unique(hashes))
    exit(0)
end

if !single && !isdir(joinpath(first(DEPOT_PATH), "registries", "General"))
    Pkg.Registry.add("General")
end

if single
    (name, version), = jlls
    if isdir(joinpath(Sys.STDLIB, name))
        println("+++ [$(VERSION)] $(name) v$(version): SKIPPED (a standard library of this Julia)")
        exit(0)
    end
    problems = check_jll(name, version)
    if isempty(problems)
        println("+++ [$(VERSION)] $(name) v$(version): OK")
    else
        println("+++ [$(VERSION)] $(name) v$(version): FAILED")
        for p in problems
            println("    - ", p)
        end
    end
    exit(isempty(problems) ? 0 : 1)
end

if oldest_julia_only
    filter!(((name, version),) -> is_oldest_julia(name, version), jlls)
    if isempty(jlls)
        println("No JLL has Julia v$(VERSION.major).$(VERSION.minor) as its oldest compatible version")
        exit(1)
    end
end

failed = String[]
for (name, version) in jlls
    cmd = `$(Base.julia_cmd()) --startup-file=no --color=yes $(abspath(PROGRAM_FILE)) --single $(name)@$(version)`
    success(pipeline(ignorestatus(cmd); stdout=stdout, stderr=stderr)) || push!(failed, "$(name) v$(version)")
end
isempty(failed) || println("+++ [$(VERSION)] FAILED: ", join(failed, ", "))
exit(length(failed))
