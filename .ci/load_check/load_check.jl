# Installs and loads JLLs on the running Julia, from the depot that
# `.ci/bb2_project/load_check/package_jlls.sh` or `.ci/bb1_project/load_check/package_jll.sh`
# packed, next to a fresh copy of `General`: the JLLs given, or else every JLL in the
# depot.  With `--oldest-julia-only`, only those whose `julia` compat allows no older Julia.
#
#   julia load_check.jl <jll-depot.tar.gz> [--oldest-julia-only] [<Name>_jll@<version>...]
#
# Into the depot, it unpacks the artifacts that this Julia's Pkg installs with the JLLs,
# from `jll-artifacts/<hash>.tar.gz` next to the depot's tarball.  With
# `LOAD_CHECK_PACKAGE_STEP` set, those that are not there yet are first downloaded from that
# Buildkite step.
#
# This runs on any Julia from v1.0 on and on any of its platforms, so it only uses the
# standard library, `git` and, before Julia v1.3, `tar`.  The checks themselves are in
# `load_jlls.jl`.

import Pkg

const LOAD_JLLS = joinpath(@__DIR__, "load_jlls.jl")

# Unpacks a gzipped tarball as Pkg unpacks artifacts, e.g. copying symbolic links where the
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
    run(`tar -xzf $(tarball) -C $(dest)`)
end

# A section of the Buildkite log, written before the output of the commands that follow
header(title) = (println(title); flush(stdout))

function main(args)
    bundle = abspath(args[1])
    flags = filter(a -> startswith(a, "--"), args[2:end])
    check_jlls = filter(a -> !startswith(a, "--"), args[2:end])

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
    for hash in hashes
        tarball = joinpath(bundle_dir, "jll-artifacts", "$(hash).tar.gz")
        if !isfile(tarball) && haskey(ENV, "LOAD_CHECK_PACKAGE_STEP")
            step = ENV["LOAD_CHECK_PACKAGE_STEP"]
            # The agent takes forward slashes on every platform
            success(pipeline(`buildkite-agent artifact download jll-artifacts/$(hash).tar.gz $(bundle_dir) --step $(step)`;
                             stdout=stdout, stderr=stderr))
        end
        if isfile(tarball)
            unpack(tarball, joinpath(depot, "artifacts", hash))
            println(hash)
            flush(stdout)
        else
            # Then Pkg fails to install it, and the check of its JLL fails
            println(stderr, "$(hash): no jll-artifacts/$(hash).tar.gz")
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
