import Downloads, Pkg, YAML
# Tells Pkg which standard libraries each Julia version ships, see `is_stdlib_jll()`
import HistoricalStdlibVersions
using SHA: sha256
using Dates

function check_pkgserver_latency(; tolerance = Hour(1))
    # Nothing to do if this is empty
    if isnothing(Pkg.pkg_server())
        return
    end

    resp = try
        headers = Pkg.PlatformEngines.get_metadata_headers(Pkg.pkg_server())
        Downloads.request("$(Pkg.pkg_server())/registries"; headers)
    catch e
        # Let us know the download of the registry went wrong, but do not hard fail
        @error "Could not download the registry" exception=(e, catch_backtrace())
        return
    end

    last_mod_idx = findfirst(h -> first(h) == "last-modified", resp.headers)
    msg = "PkgServer: " * resp.url
    delay = if !isnothing(last_mod_idx)
        last_mod = last(resp.headers[last_mod_idx])
        msg *= " -- last updated: " * last_mod
        # Manually strip the "GMT" timezone and hope it never changes.
        # Do not error out if parsing fails.
        dt = tryparse(DateTime, replace(last_mod, " GMT"=>""), dateformat"e, d u y H:M:S")
        # If parsing did fail, set the delay to 0.
        isnothing(dt) ? Second(0) : now(UTC) - dt
    else
        Second(0)
    end
    delay > Second(0) && (msg *= " (" * string(Dates.canonicalize(round(delay, Second))) * " ago)")
    @info(msg)
    annotate(msg, style="info", context="pkg")
    if delay > tolerance
        @warn "The PkgServer registry is older than $(tolerance)"
        annotate("The PkgServer registry is older than $(tolerance)", style = "warning", context="pkg")
    end
end

# A trigger step creates the `yggdrasil-register` build as the creator of the current build,
# i.e. the Buildkite org member whose email matches the commit author.  Builds by authors
# without a Buildkite account have no creator and can always trigger, but org members need
# build access to `yggdrasil-register`, or the trigger fails instantly without any log.
# Org admins have access without being on a team, and the ones merging here are on the
# committers team, so that team is treated as having access too.
const REGISTER_TEAMS = ("yggdrasil-build-and-read", "committers-at-julialang-slash-committers")
function check_register_access()
    creator = get(ENV, "BUILDKITE_BUILD_CREATOR", "")
    teams = filter(!isempty, split(get(ENV, "BUILDKITE_BUILD_CREATOR_TEAMS", ""), ':'))
    # No teams means either no Buildkite account, or a member we cannot tell apart from one.
    if isempty(teams) || any(in(REGISTER_TEAMS), teams)
        return
    end
    msg = """
        This build was attributed to Buildkite user $(creator), who is not a member of the
        `yggdrasil-build-and-read` team, so triggering registration will fail. Ask a Buildkite
        admin to add them to that team, then retry the trigger job.
        """
    @warn(msg)
    annotate(msg, style="warning", context="register-access", append=false)
end

# Remove a project's metadata files left over from a previous BB1 run.  The generator runs
# once per project in the same checkout, and the launcher uploads the files of every project
# afterwards, so this must not touch the files of other projects.
function cleanup_metadata!(project_basename)
    for ext in (".meta.json", ".platforms.list", ".reuse.json", ".julia_compat")
        rm(joinpath(YGGDRASIL_BASE, project_basename * ext); force=true)
    end
end

function upload_pipeline(definition)
    try
        open(`buildkite-agent pipeline upload --no-interpolation`, stdout, write=true) do io
            YAML.write(io, definition)
        end
    catch e
        @error("pipeline upload failed", e)
        YAML.write(stdout, definition)
        println()
        rethrow()
    end
end

function annotate(annotation; context="default", style="info", append=true)
    @assert style in ("success", "info", "warning", "error")
    append = append ? `--append` : ``
    cmd = `buildkite-agent annotate --style $(style) --context $(context) $(append)`
    try
        open(cmd, stdout, write=true) do io
            write(io, annotation)
        end
    catch err
        @error("Unable to annotate", annotation, err)
    end
end

agent() = Dict(
    :queue => "yggdrasil",
    :arch => "x86_64",
    :os => "linux",
    :sandbox_capable => "true"
)

# The agents' scheduler reserves 4 GiB for an untagged job and kills it beyond 16 GiB.
# Builds of these projects, or of any project under these directories, need more: most peaked at
# 19-45 GiB (2026-11), and LLVM links many large binaries in parallel. They declare it: the
# request is what the scheduler reserves, the limit the job's `memory.max`. A project whose
# builds get OOM-killed belongs in this list.
#
# The request is typical use, not the peak: these builds average 4-8 GiB and 3-10 CPUs, and the
# peaks of concurrent jobs rarely coincide (host memory stayed near half the sum of their peaks).
# Reserving the peak kept jobs queued on agents with hundreds of GiB free.
const LARGE_MEMORY_PROJECTS = [
    "A/AIE_LLVM_Toolchain",
    "A/AMDGPU_LLVM_Backend",
    "C/CUDA/CUDA_Tile",
    "C/cupynumeric",
    "E/Enzyme",
    "L/LLVM",
    "L/LLVMGPU",
    "L/libcxxwrap_julia",
    "L/libigc",
    "L/libjulia",
    "L/libpolymake_julia",
    "M/mlir_aie",
    "O/ONNXRuntime/ONNXRuntime_CUDA",
    "O/OpenCV/OpenCV",
    "O/OpenCV/OpenCV_CUDA",
    "V/VTK",
    "V/VTK_julia",
]

# Single builds, as `(project, platform)`, that need more memory in projects whose other builds
# don't. The platform is the one in the build's step label.
const LARGE_MEMORY_BUILDS = [
    # Links five GCC executables of riscv64 code in parallel, which takes over 16 GiB
    ("G/GCC/GCC@11", "riscv64-linux-gnu => riscv64-linux-gnu"),
    ("G/GCC/GCC@12", "riscv64-linux-gnu => riscv64-linux-gnu"),
    ("G/GCC/GCC@13", "riscv64-linux-gnu => riscv64-linux-gnu"),
    ("G/GCC/GCC@14", "riscv64-linux-gnu => riscv64-linux-gnu"),
    ("G/GCC/GCC@15", "riscv64-linux-gnu => riscv64-linux-gnu"),
]

is_large_memory(project::AbstractString) =
    any(p -> project == p || startswith(project, p * "/"), LARGE_MEMORY_PROJECTS)

large_memory_agent() = merge(agent(), Dict(
    :sched_cpus => "4",
    :sched_cpus_limit => "16",
    :sched_mem_gib => "12",
    :sched_mem_limit_gib => "64",
))

# BinaryBuilder2 projects are scheduled, built and registered with their own Julia.  It needs
# strict matching of the `sanitize` platform tag (JuliaLang/julia#63647) to resolve JLLs.
const BB1_JULIA_VERSION = "1.13.2"
const BB2_JULIA_VERSION = "1.14.0-alpha2"

plugins(julia_version) = Pair{String, Union{Nothing, Dict}}[
    "JuliaCI/julia#v1" => Dict(
        "persist_depot_dirs" => "packages,artifacts,compiled",
        "version" => julia_version,
        "artifacts_size_limit" => string(120 << 30), # 120 GiB
    ),
    "JuliaCI/merge-commit" => nothing
]


safe_name(fn::AbstractString) = replace(fn, r"[^A-Za-z0-9_\-:]"=>"-")

wait_step() = Dict(:wait => nothing)
group_step(name, steps) = Dict(:group => name, :steps => steps)

function env()
    _env = Dict(
        "JULIA_PKG_SERVER" => "us-east.pkg.julialang.org",
        "JULIA_PKG_SERVER_REGISTRY_PREFERENCE" => "eager",
        "JULIA_REGISTRYCI_AUTOMERGE" => "true",
        "YGGDRASIL" => "true",
        "GIT_CONFIG_NOSYSTEM" => "true",
    )

    # If the scheduler itself has `JULIA_DEBUG` applied,
    # pass it through to build and register steps
    if haskey(ENV, "JULIA_DEBUG")
        _env["JULIA_DEBUG"] = ENV["JULIA_DEBUG"]
    end

    return _env
end

abstract type AbstractStep; end

abstract type AbstractBuildStep <: AbstractStep; end
struct BB1BuildStep <: AbstractBuildStep
    name::String
    project::String
    platform::String
end

# Buildkite rejects keys longer than 100 characters, which platforms with several
# tags (e.g. cross toolchains) can exceed; keep such keys unique with a hash.
function limit_key_length(key::String)
    length(key) <= 100 && return key
    return "$(first(key, 90))-$(bytes2hex(sha256(key))[1:9])"
end

bb1_step_key(project_name::String, platform::String) =
    limit_key_length("$(safe_name(project_name))--$(safe_name(platform))")
step_key(bs::BB1BuildStep) = bb1_step_key(bs.project, bs.platform)

struct BB2BuildStep <: AbstractBuildStep
    name::String
    project::String
    platform::String
    build_hash::String
    dependencies::Vector{String}
    # The registry snapshots that `build_hash` was computed against (see `scheduler.jl`)
    registry_hashes::String
end

# Pins the registries of a BinaryBuilder2 session to the snapshots that `scheduler.jl`
# computed the build and package hashes against, so that it computes the same hashes.
registry_hashes_flag(registry_hashes::AbstractString) =
    isempty(registry_hashes) ? "" : "--registry-hashes=$(registry_hashes)"

is_large_memory(bs::AbstractBuildStep) =
    is_large_memory(bs.project) || (bs.project, bs.platform) in LARGE_MEMORY_BUILDS

step_key(bs::BB2BuildStep) = "$(safe_name(bs.project))--$(bs.build_hash[5:13])"
universe_name(bs::BB2BuildStep) = "$(safe_name(bs.project))-$(YGGDRASIL_COMMIT)"

function universe_flag(s)
    # If we're on a PR, build within a named universe
    if get(ENV, "BUILDKITE_PULL_REQUEST", "false") != "false"
        return "--universe=$(universe_name(s))"
    end
    return ""
end

function render(bs::AbstractBuildStep)
    build_plugins = plugins(julia_version(bs))

    # On BB1, we pass the platform to build for, on BB2 we identify by build hash
    if isa(bs, BB1BuildStep)
        build_sh_args = "$(bs.platform)"
    else
        build_sh_args = "$(universe_flag(bs)) --build-hashes=$(bs.build_hash) $(registry_hashes_flag(bs.registry_hashes)) --archive-dir=products"
    end

    build_env = merge(env(), Dict(
        # These are all BinaryBuilder1 specific, but they don't hurt to send to BB2
        "BINARYBUILDER_AUTOMATIC_APPLE" => "true",
        "BINARYBUILDER_USE_CCACHE" => "true",
        "BINARYBUILDER_STORAGE_DIR" => "/cache/yggdrasil",
        "BINARYBUILDER_CCACHE_DIR" => "/sharedcache/ccache",
        "BINARYBUILDER_CLONES_DIR" => "/sharedcache/clones",
        "BINARYBUILDER_NPROC" => "16", # Limit parallelism somewhat to avoid OOM for LLVM
        "AWS_DEFAULT_REGION" => "us-east-1",

        # Set the julia project to either the BB1 or BB2 project
        "JULIA_PROJECT_RELATIVE" => julia_project_relative(bs),
    ))

    return Dict(
        :key => step_key(bs),
        :label => "build -- $(bs.name) -- $(bs.platform)",
        :agents => is_large_memory(bs) ? large_memory_agent() : agent(),
        :plugins => build_plugins,
        :timeout_in_minutes => 300,
        :priority => IS_PR ? -2 : -1,
        :commands => ["""
        YGGDRASIL_BASE=\$(pwd)
        cd $(bs.project)
        "\${YGGDRASIL_BASE}/.buildkite/build.sh" $(build_sh_args)
        cd "\${YGGDRASIL_BASE}"
        """],
        :env => build_env,
        :artifacts => [
            "$(bs.project)/products/*"
        ]
    )
end

abstract type AbstractRegisterStep <: AbstractStep; end
struct BB1RegisterStep <: AbstractRegisterStep
    name::String
    project::String
    skip_build::Bool
    num_platforms::Int
end

step_key(rs::BB1RegisterStep) = "register-$(safe_name(rs.project))"

# A BinaryBuilder2 package is registered by a single step, which also registers the other
# packages of the projects that build it, and the versions of those packages that other
# projects build (see `bb2_registration_groups()` in `generator.jl`).  E.g. one step
# registers both versions of `Glibc` (from `G/Glibc/Glibc@2.17` and `Glibc@2.19`), and one
# registers both JLLs of `L/LLVM/ClangBootstrap@17`.
struct BB2RegisterStep <: AbstractRegisterStep
    # The names of the packages this step registers, joined with `+`
    name::String
    # Projects to register, in dependency order and ascending order of the version they build
    projects::Vector{String}

    # Build steps, and the step keys of other registrations
    dependencies::Vector{Union{AbstractStep,String}}

    # The registry snapshots that the builds' hashes were computed against (see `scheduler.jl`)
    registry_hashes::String
end
bb2_register_key(name::AbstractString) = limit_key_length("register-bb2-$(safe_name(name))")
step_key(rs::BB2RegisterStep) = bb2_register_key(rs.name)
step_key(key::String) = key
universe_name(rs::BB2RegisterStep) = "$(safe_name(rs.name))-$(YGGDRASIL_COMMIT)"

function render(rs::AbstractRegisterStep)
    register_env = env()
    register_env["NAME"] = rs.name
    if isa(rs, BB1RegisterStep)
        register_env["PROJECT"] = rs.project
    else
        register_env["PROJECTS"] = join(rs.projects, " ")
        # Without these, a registry update since the builds would change their hashes, and
        # registration would rebuild them instead of using their artifacts
        register_env["BB2_REGISTRY_HASHES"] = rs.registry_hashes
    end
    register_env["BUILD_ID"] = get(ENV, "BUILDKITE_BUILD_ID", "")
    register_env["JULIA_PROJECT_RELATIVE"] = julia_project_relative(rs)
    register_env["JULIA_VERSION"] = julia_version(rs)
    if isa(rs, BB1RegisterStep)
        if rs.skip_build
            register_env["SKIP_BUILD"] = "true"
        end

        # Trying to upload too many release artifacts at once with `ghr` results in exceeding
        # GitHub's API secondary rate limits.
        # Ref: <https://github.com/JuliaPackaging/BinaryBuilder.jl/pull/1334>.
        # The registration gate admits three jobs, so cap each upload at four requests.
        concurrency = 4
        @info "Setting ghr concurrency" rs.name concurrency
        register_env["BINARYBUILDER_GHR_CONCURRENCY"] = string(concurrency)
    elseif get(ENV, "BUILDKITE_PULL_REQUEST", "false") != "false"
        # A named universe deploys to `bb2/<universe>` branches and suffixed release tags,
        # keeping PR registrations off the default branches.
        register_env["BB2_UNIVERSE"] = universe_name(rs)
    end

    out = Dict(
        :key => step_key(rs),
        :label => "trigger registration -- $(rs.name)",
        :trigger => "yggdrasil-register",
        :build => Dict(
            :message => "Register $(rs.name)",
            :commit => ENV["BUILDKITE_COMMIT"],
            :branch => ENV["BUILDKITE_BRANCH"],
            :env => register_env,
        ),
        :async => false,
    )

    if isa(rs, BB2RegisterStep)
        out[:depends_on] = step_key.(rs.dependencies)
    end

    return out
end

# Registers the BinaryBuilder2 packages of `projects` (in dependency order) that
# `package_hashes` selects, with the artifacts of the builds that `build_hashes` selects,
# into a local universe without deploying them, and uploads their JLLs, with a registry for
# them, as the depot `jll-depot.tar.gz`, and each of their artifacts that a load-check agent
# may install as `jll-artifacts/<hash>.tar.gz`.  It waits for the steps of those builds,
# `dependencies`.  This runs the pull request's code, but without any secrets.
struct BB2PackageStep <: AbstractStep
    projects::Vector{String}
    dependencies::Vector{AbstractStep}
    build_hashes::Vector{String}
    package_hashes::Vector{String}
    # The registry snapshots that these hashes were computed against (see `scheduler.jl`)
    registry_hashes::String
end
step_key(::BB2PackageStep) = "package-bb2-jlls"

function render(ps::BB2PackageStep)
    return Dict(
        :key => step_key(ps),
        :label => ":package: package JLLs locally",
        :depends_on => step_key.(ps.dependencies),
        :agents => agent(),
        :plugins => plugins(BB2_JULIA_VERSION),
        :timeout_in_minutes => 90,
        :commands => [join(filter(!isempty, [
            ".ci/bb2_project/load_check/package_jlls.sh",
            "--build-hashes=$(join(ps.build_hashes, ","))",
            "--package-hashes=$(join(ps.package_hashes, ","))",
            registry_hashes_flag(ps.registry_hashes),
            ps.projects...,
        ]), " ")],
        :env => env(),
        :artifacts => ["jll-depot.tar.gz", "jll-artifacts/*.tar.gz"],
    )
end

# Installs JLLs from the depot `jll-depot.tar.gz` that the step `package_key` uploaded, on
# Julia `julia_version` on `agents`, with those of their artifacts that this Julia selects,
# next to a fresh `General`, and loads them and their products (see
# `.ci/load_check/load_check.jl`, which gets `args` after the depot).
struct LoadCheckStep <: AbstractStep
    key::String
    label::String
    agents::Dict{Symbol,String}
    julia_version::String
    package_key::String
    args::Vector{String}
    env::Dict{String,String}
end
step_key(ls::LoadCheckStep) = ls.key

function render(ls::LoadCheckStep)
    env_ = merge(env(), ls.env)
    # Julia v1.9 bundles a libopenlibm that asks for an executable stack, which glibc 2.41
    # and later refuse to load unless told otherwise; General's CI sets the same.
    ls.julia_version == "1.9" && (env_["GLIBC_TUNABLES"] = "glibc.rtld.execstack=2")
    return Dict(
        :key => step_key(ls),
        :label => ls.label,
        :depends_on => [ls.package_key],
        :agents => ls.agents,
        :plugins => [
            # The check uses its own depot, with its own copy of `General`
            "JuliaCI/julia#v1" => Dict("version" => ls.julia_version, "update_registry" => false),
            # The scripts of the merge commit, as the package step ran them
            "JuliaCI/merge-commit" => nothing,
        ],
        :timeout_in_minutes => 60,
        :commands => [
            "buildkite-agent artifact download jll-depot.tar.gz . --step $(ls.package_key)",
            join(["julia .ci/load_check/load_check.jl jll-depot.tar.gz"; ls.args], " "),
        ],
        :env => env_,
    )
end

# The BinaryBuilder2 JLLs `jlls` (`<Name>_jll@<version>`): those that, with `oldest_only`,
# have a `julia` compat that allows no older Julia (see `oldest_julia()`), otherwise all of
# them.  Their artifacts are those that the package step uploaded.
function bb2_load_check_step(julia_version, oldest_only, jlls, package_key)
    return LoadCheckStep(
        "load-check-bb2-julia-$(safe_name(julia_version))",
        ":julia: load JLLs -- Julia $(julia_version)",
        agent(), julia_version, package_key,
        [oldest_only ? ["--oldest-julia-only"] : String[]; jlls],
        Dict("LOAD_CHECK_PACKAGE_STEP" => package_key),
    )
end

# A platform that BinaryBuilder (v1) JLLs are load-checked on, on pull requests.
struct LoadCheckPlatform
    # The platform's triplet without the tags of its variants (C++ string ABI, libgfortran
    # version, Julia version, ...): the agents can load the builds for all of them
    triplet::String
    # The agents that run Julia natively for this platform
    agents::Dict{Symbol,String}
    # The oldest Julia that was released for this platform
    oldest_julia::VersionNumber
end

# The first platform also checks the platform-independent (`any`) JLLs.
#
# The agents of this pipeline's Buildkite cluster all run x86_64 Linux, and a step that asks
# for a queue that the cluster does not have makes Buildkite reject the whole pipeline.  The
# macOS, Windows and aarch64 Linux agents that test Julia itself are in another cluster; a
# platform can be added here once this cluster has agents that run Julia natively for it.
const BB1_LOAD_CHECK_PLATFORMS = [
    LoadCheckPlatform("x86_64-linux-gnu", agent(), v"1.0"),
]

# Whether `triplet` names a build for the platform with the base triplet `base`: that one,
# possibly with an OS version, or one of its variants
is_build_for(base::AbstractString, triplet::AbstractString) =
    startswith(triplet, base) && occursin(r"^[0-9.]*(-|$)", SubString(triplet, ncodeunits(base) + 1))

# The JLLs that need the `libLLVM_jll` of their own LLVM version (see
# `configure_extraction()` in `L/LLVM/common.jl`).  That is a standard library, so they load
# only on a Julia that ships the same LLVM, and some LLVM versions are in no Julia release.
const LLVM_JLLS = Set{String}(["Clang", "LLVM", "LLVM_utils", "MLIR"])

# Whether the latest release of the Julia minor version `julia_version` (e.g. `1.12`) ships
# the JLL `name` (without its `_jll` suffix) as a standard library
function is_stdlib_jll(name::AbstractString, julia_version::AbstractString)
    v = VersionNumber(julia_version)
    stdlibs = Pkg.Types.get_last_stdlibs(VersionNumber(v.major, v.minor, typemax(v.patch)))
    return any(info -> info.name == "$(name)_jll", values(stdlibs))
end

# Whether the load check can load the JLL `name` on Julia `julia_version`: a Julia pins the
# JLLs that it ships as standard libraries to its own version, whichever one is asked for.
is_load_checked(name::AbstractString, julia_version::AbstractString) =
    name ∉ LLVM_JLLS && !is_stdlib_jll(name, julia_version)

# The Julia versions to load a JLL on: the oldest and the newest minor version (as a version
# for the `JuliaCI/julia` Buildkite plugin) that its `julia` compat allows, from
# `oldest_julia` up to the Julia that runs BinaryBuilder here.  General's AutoMerge
# installs a registered JLL on the same two.  The oldest has no other floor: a JLL that does
# not load on the oldest Julia it claims to support should raise its `julia_compat`.  There
# are several compat specifiers if the recipe calls `build_tarballs()` with different ones,
# and no versions if they only allow a Julia that is not released yet.
function load_check_julia_versions(julia_compats::Vector{<:AbstractString}, oldest_julia::VersionNumber)
    specs = Pkg.Types.semver_spec.(julia_compats)
    minors = filter(oldest_julia.minor:VersionNumber(BB1_JULIA_VERSION).minor) do minor
        any(spec -> VersionNumber(1, minor, 99) in spec, specs)
    end
    return isempty(minors) ? String[] : unique(["1.$(first(minors))", "1.$(last(minors))"])
end

# On pull requests, the JLL of a BinaryBuilder (v1) project is packaged from the builds that
# the load-check agents of `platform` can load, `dependencies`, without deploying it
# anywhere, and uploaded as the depot `jll-depot.tar.gz` (see
# `.ci/bb1_project/load_check/package_jll.sh`).  Its artifacts are the tarballs that the
# build steps uploaded.  This runs the pull request's code, but without any secrets.
struct BB1PackageStep <: AbstractStep
    project::String
    platform::LoadCheckPlatform
    dependencies::Vector{BB1BuildStep}
end
step_key(ps::BB1PackageStep) =
    limit_key_length("package-$(safe_name(ps.project))--$(safe_name(ps.platform.triplet))")

function render(ps::BB1PackageStep)
    triplets = [bs.platform for bs in ps.dependencies]
    return Dict(
        :key => step_key(ps),
        :label => ":package: package JLL locally -- $(ps.project) -- $(ps.platform.triplet)",
        :depends_on => step_key.(ps.dependencies),
        :agents => agent(),
        :plugins => plugins(BB1_JULIA_VERSION),
        :timeout_in_minutes => 90,
        :commands => [".ci/bb1_project/load_check/package_jll.sh $(Base.shell_escape(ps.project, triplets...))"],
        :env => env(),
        :artifacts => ["jll-depot.tar.gz"],
    )
end

# The JLL that `ps` packaged, on an agent of the platform it was packaged for
function bb1_load_check_step(ps::BB1PackageStep, julia_version)
    triplet = ps.platform.triplet
    return LoadCheckStep(
        limit_key_length("load-check-$(safe_name(ps.project))--$(safe_name(triplet))-julia-$(safe_name(julia_version))"),
        ":julia: load JLL -- $(ps.project) -- $(triplet) -- Julia $(julia_version)",
        ps.platform.agents, julia_version, step_key(ps), String[], Dict{String,String}(),
    )
end

exec(cmd; stdout=Base.stdout, stderr=Base.stderr) = run(pipeline(cmd; stderr, stdout))

YGGDRASIL_BASE = dirname(@__DIR__)
YGGDRASIL_COMMIT = get(ENV, "BUILDKITE_COMMIT", "1a2b3c")[1:6]
bb1_julia_project = joinpath(YGGDRASIL_BASE, ".ci/bb1_project")
bb2_julia_project = joinpath(YGGDRASIL_BASE, ".ci/bb2_project")
function julia(args; julia_project=bb1_julia_project, stdout = Base.stdout, stderr = Base.stderr)
    return exec(`$(Base.julia_cmd()) --project=$(julia_project) $args`; stdout, stderr)
end

# We pass around repo-relative paths here so that we don't get stymied
# by the repository directory changing when running on a different machine
# from the scheduler.
function julia_project_relative(s)
    if isa(s, BB1BuildStep) || isa(s, BB1RegisterStep)
        return ".ci/bb1_project"
    else
        return ".ci/bb2_project"
    end
end

julia_version(s) = isa(s, BB1BuildStep) || isa(s, BB1RegisterStep) ? BB1_JULIA_VERSION : BB2_JULIA_VERSION

# Runs `generator.jl` for the BinaryBuilder2 projects on BinaryBuilder2's Julia, since the build
# hashes that `scheduler.jl` computes depend on the Julia version.
function bb2_schedule_step(projects)
    return Dict(
        :key => "schedule-bb2",
        :label => ":runner: Schedule BinaryBuilder2 builds",
        :agents => agent(),
        :plugins => plugins(BB2_JULIA_VERSION),
        :timeout_in_minutes => 60,
        :commands => ["julia .buildkite/generator.jl $(Base.shell_escape(projects...))"],
        :env => env(),
    )
end

# We will use the BinaryBuilder2 environment if there is a `using BinaryBuilder2` in the build_tarballs.jl file
function uses_bb2(project)
    build_tarballs_path = joinpath(YGGDRASIL_BASE, project, "build_tarballs.jl")
    build_tarballs_contents = String(read(open(build_tarballs_path)))
    return any(startswith.(split(build_tarballs_contents, "\n"), ("using BinaryBuilder2",)))
end
