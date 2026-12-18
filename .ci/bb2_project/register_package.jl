using BinaryBuilder2
using BinaryBuilder2: import_archives

# Registers the projects given in `ARGS`, in order.  They all go through one `BuildMeta`,
# so their versions stack on top of each other in the JLL repository, and each version gets
# its own registry pull request, based on the pull request of the version before it.
#
# `--build-hashes=<list>` and `--package-hashes=<list>` in `ARGS` select builds and packages
# as they do for a `build_tarballs.jl`: the selected packages are registered with the
# artifacts of the selected builds alone, and the others are skipped.
#
# `--registry-hashes=<name>=<tree hash>,...` pins the registries to the snapshots that the
# build hashes were computed against (see `scheduler.jl`).  Otherwise a JLL registered since
# then, e.g. a new version of a host tool, changes the build hashes, none of the imported
# archives match, and every build runs again.  It does not affect where the packages are
# registered: that is a fresh clone of the target registry.
#
# With `BB2_EXPORT_DIR` set (for the load check), nothing is deployed or registered anywhere:
# the projects are registered into a throwaway local universe, and each JLL version that
# it registers is exported, with the universe's registry, to a depot and its artifacts to
# tarballs, in that directory (see `load_check/export_depot.jl`).
const EXPORT_DIR = get(ENV, "BB2_EXPORT_DIR", nothing)
EXPORT_DIR === nothing || include(joinpath(@__DIR__, "load_check", "export_depot.jl"))
hash_list(flag) = [MultiHash(h) for arg in ARGS if startswith(arg, "$(flag)=")
                   for h in split(arg[length(flag)+2:end], ","; keepempty=false)]
registry_hashes = Dict{String,String}()
for arg in ARGS
    startswith(arg, "--registry-hashes=") || continue
    merge!(registry_hashes, BinaryBuilder2.parse_registry_hashes(arg[length("--registry-hashes=")+1:end]))
end
projects = filter(arg -> !startswith(arg, "--"), ARGS)
meta = BuildMeta(;
    universe_name=EXPORT_DIR === nothing ? get(ENV, "BB2_UNIVERSE", nothing) : nothing,
    deploy_org=EXPORT_DIR === nothing ? "JuliaBinaryWrappers" : nothing,
    register=EXPORT_DIR === nothing ? "JuliaRegistries/General" : false,
    build_hash_list=hash_list("--build-hashes"),
    package_hash_list=hash_list("--package-hashes"),
    registry_hashes,
    verbose=true,
)

for project in projects
    # Import the archives built for this project, then run its `build_tarballs.jl`, which
    # finds everything in the build cache and so only packages and registers.
    import_archives(meta.build_cache, joinpath(project, "products"))
    run_build_tarballs(meta, joinpath(project, "build_tarballs.jl"))
    # The universe keeps only the latest version of each JLL, so export them right away
    EXPORT_DIR === nothing || export_jll_versions!(meta.universe.depot_path, EXPORT_DIR)
end
EXPORT_DIR === nothing || export_registries!(meta.universe.depot_path, EXPORT_DIR)
