# Installs and loads JLLs on the running Julia, from the depot that
# `.ci/bb2_project/load_check/package_jlls.sh` or `.ci/bb1_project/load_check/package_jll.sh`
# packed, next to a fresh copy of `General`: the JLLs given, or else every JLL in the
# depot.  With `--oldest-julia-only`, only those whose `julia` compat allows no older Julia.
#
#   julia load_check.jl <jll-depot.tar.gz> [--oldest-julia-only] [<Name>_jll@<version>...]
#
# Into the depot, it unpacks the artifacts that this Julia's Pkg installs with the JLLs,
# from where the depot's packaging put them:
#  - `jll-artifacts/<hash>.tar.gz` next to the depot's tarball (BinaryBuilder2).  With
#    `LOAD_CHECK_PACKAGE_STEP` set, those that are not there yet are first downloaded from
#    that Buildkite step.
#  - the tarball of a build, at the path next to the depot's tarball that the depot's
#    `artifacts.toml` gives for the artifact's tree hash (BinaryBuilder v1).  On Buildkite,
#    those that are not there yet are first downloaded from the step that built them.
#
# This runs on any Julia from v1.0 on and on any of its platforms, so it only uses the
# standard library, `git` and, before Julia v1.3, `tar`.  The checks themselves are in
# `load_jlls.jl`.

import Pkg

const LOAD_JLLS = joinpath(@__DIR__, "load_jlls.jl")

# Unpacks a compressed tarball as Pkg unpacks artifacts, e.g. copying symbolic links where the
# file system has none
function unpack(tarball::String, dest::String)
    mkpath(dest)
    if isdefined(Pkg, :PlatformEngines) && isdefined(Pkg.PlatformEngines, :unpack)
        try
            if isdefined(Pkg.PlatformEngines, :probe_platform_engines!)
                Pkg.PlatformEngines.probe_platform_engines!()
            end
            Pkg.PlatformEngines.unpack(tarball, dest)
            return
        catch e
            println(stderr, "Pkg cannot unpack $(tarball), trying tar: ", sprint(showerror, e))
        end
    end
    run(`tar -xf $(tarball) -C $(dest)`)
end

# The explanation that a recipe's author needs when the check runs on a Julia that no JLL
# with binaries supports
function explain_unsupported_julia()
    println("+++ JLLs do not load on Julia v$(VERSION.major).$(VERSION.minor)")
    println("""
    This check runs on every Julia version that the recipe's `julia_compat` allows, and that
    includes Julia v$(VERSION.major).$(VERSION.minor).  A JLL with binaries needs Julia v1.3 or later, so users of
    this Julia could install the JLL but never load it.

    To fix this, pass the oldest Julia version that the JLL should support to
    `build_tarballs()` in the recipe, e.g.

        build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
                       julia_compat="1.6")

    Without it, `julia_compat` is "1.0".  Yggdrasil's recipes usually support Julia v1.6
    and later, and BinaryBuilder requires as much for most platforms.""")
end

# A section of the Buildkite log, written before the output of the commands that follow
header(title) = (println(title); flush(stdout))

function main(args)
    bundle = abspath(args[1])
    flags = filter(a -> startswith(a, "--"), args[2:end])
    check_jlls = filter(a -> !startswith(a, "--"), args[2:end])

    if VERSION < v"1.3"
        explain_unsupported_julia()
        exit(1)
    end

    work_dir = mktempdir()
    unpack(bundle, work_dir)
    depot = joinpath(work_dir, "jll-depot")

    header("--- Cloning General")
    # A plain directory rather than a git repository, so that no Julia version tries to
    # update it
    clone = joinpath(work_dir, "General")
    run(`git clone --quiet --depth=1 https://github.com/JuliaRegistries/General $(clone)`)
    general = joinpath(depot, "registries", "General")
    mkpath(general)
    for entry in readdir(clone)
        entry == ".git" || cp(joinpath(clone, entry), joinpath(general, entry))
    end

    # Besides that depot, only Julia's bundled depot, with its precompiled standard libraries
    bundled_depot = abspath(Sys.BINDIR, Base.DATAROOTDIR, "julia")
    env = copy(ENV)
    env["JULIA_DEPOT_PATH"] = join([depot, bundled_depot], Sys.iswindows() ? ';' : ':')
    env["JULIA_PKG_SERVER"] = ""
    env["JULIA_PKG_GC_AUTO"] = "0"
    load_jlls(args; color="yes") =
        setenv(`$(Base.julia_cmd()) --startup-file=no --color=$(color) $(LOAD_JLLS) $(args)`, env)

    header("--- Unpacking the artifacts that this Julia installs")
    bundle_dir = dirname(bundle)
    hashes = filter(!isempty, split(read(load_jlls(["--list-artifacts"]; color="no"), String), r"\r?\n"))
    build_tarballs_toml = joinpath(depot, "artifacts.toml")
    build_tarballs = isfile(build_tarballs_toml) ? Pkg.TOML.parsefile(build_tarballs_toml) : Dict{String,Any}()
    # The agent takes forward slashes on every platform
    download(args) = success(pipeline(`buildkite-agent artifact download $(args)`; stdout=stdout, stderr=stderr))
    for hash in hashes
        tarball = joinpath(bundle_dir, "jll-artifacts", "$(hash).tar.gz")
        if haskey(build_tarballs, hash)
            tarball = joinpath(bundle_dir, split(build_tarballs[hash], '/')...)
            isfile(tarball) || !haskey(ENV, "BUILDKITE") || download([build_tarballs[hash], bundle_dir])
        elseif !isfile(tarball) && haskey(ENV, "LOAD_CHECK_PACKAGE_STEP")
            download(["jll-artifacts/$(hash).tar.gz", bundle_dir, "--step", ENV["LOAD_CHECK_PACKAGE_STEP"]])
        end
        if isfile(tarball)
            unpack(tarball, joinpath(depot, "artifacts", hash))
            println(hash)
            flush(stdout)
        else
            # Then Pkg fails to install it, and the check of its JLL fails
            println(stderr, "$(hash): no $(tarball)")
        end
    end

    jlls = filter(!isempty, readlines(joinpath(depot, "jlls.txt")))
    for jll in check_jlls
        if !(jll in jlls)
            println(stderr, "$(jll) is not in the depot, which holds: $(join(jlls, " "))")
            exit(1)
        end
    end
    # Only the JLLs' own registry provides them: before v1.5, Pkg applies the version ranges
    # in `General`'s `Compat.toml` and `Deps.toml` to the versions of other registries too.
    names = unique([first(split(jll, "@")) for jll in jlls])
    registry_toml = joinpath(general, "Registry.toml")
    lines = filter(readlines(registry_toml)) do line
        !any(name -> occursin("name = \"$(name)\",", line), names)
    end
    write(registry_toml, join(lines, "\n") * "\n")

    isempty(check_jlls) && (check_jlls = jlls)
    checks = run(ignorestatus(load_jlls([flags; check_jlls])))
    # Killed by a signal, its exit code is 0
    code = success(checks) ? 0 : max(checks.exitcode, 1)
    # Read-only files, e.g. of the clone, cannot be removed on every platform
    try
        rm(work_dir; recursive=true, force=true)
    catch
    end
    exit(code)
end

main(ARGS)
