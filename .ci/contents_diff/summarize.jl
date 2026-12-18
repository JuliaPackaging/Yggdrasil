# Summarize the contents of the tarballs that a build job built, and those of the previous
# release for the same platforms, for `check.jl` to compare.
#
#     julia summarize.jl <products directory>
#
# Writes `<tarball>.contents.toml` next to each tarball.  Doing this in the build jobs
# spares any single job from downloading the tarballs of all platforms.
#
# BinaryBuilder names its tarballs `<name>.v<version>.<platform>.tar.*`.  BinaryBuilder2
# names its archives by hashes, so `SUMMARIZE_CONTENTS` has a line for each of them:
# `<file> <JLL> <artifact> <version> <platform>`, see `archives()` in `scheduler.jl`.

using Downloads, Pkg
using Base.BinaryPlatforms

include("contents.jl")

# A dependency of both BinaryBuilder and BinaryBuilder2, but not of their projects, so
# `using` can't find it
const ObjectFile = Base.require(Base.PkgId(Base.UUID("d8793406-e978-5875-9003-1fc021f44a92"), "ObjectFile"))

# Files in `bin` that aren't executables
const NOT_EXECUTABLE = r"\.(a|la|lib|def|exp|pdb|pc)$"i

# The C, C++ and compiler runtimes: which of them a binary links is up to the toolchain
const RUNTIMES = Set(["c", "m", "dl", "rt", "pthread", "thr", "util", "resolv", "execinfo", "kvm", "devstat",
                      "stdc++", "c++", "c++abi", "cxxrt", "gcc_s", "gcc_s_seh", "gcc_s_sjlj", "atomic", "ssp",
                      "unwind", "gfortran", "quadmath", "gomp", "omp", "winpthread"])

# Whether `library`, as linked by a binary for `platform`, belongs to the toolchain or the OS
function is_system_library(library, platform)
    file = lowercase(basename(library))
    stem(file) ∈ RUNTIMES && return true
    platform === nothing && return false
    Sys.isapple(platform) && return startswith(library, r"/usr/lib/|/System/")
    # There is no telling all DLLs of Windows, but unlike them those of JLLs are named `lib*.dll`
    Sys.iswindows(platform) && return !startswith(file, "lib")
    return startswith(file, r"ld-|ld64\.so|libc\.musl-")
end

# ELF, MachO (either endianness, or universal) and PE
const MAGICS = [b"\x7fELF", b"\xfe\xed\xfa\xce", b"\xfe\xed\xfa\xcf", b"\xce\xfa\xed\xfe",
                b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"MZ"]
function is_object_file(path)
    start = open(io -> read(io, 4), path)
    return any(magic -> first(start, length(magic)) == magic, MAGICS)
end

# `DynamicLinks` throws for these.  Only ask this of ELF files: `isdynamic` misses DLLs
# without an `.idata` section, whose links can be read.
is_static(oh) = oh isa ObjectFile.ELF.ELFHandle && !ObjectFile.isdynamic(oh)

# The libraries that the object file at `path` links
function linked_libraries(path)
    return open(path) do io
        [ObjectFile.path(link) for oh in ObjectFile.readmeta(io) if !is_static(oh)
                               for link in ObjectFile.DynamicLinks(oh)]
    end
end

# The contents of an unpacked tarball
function Contents(dir::AbstractString, platform)
    contents = Contents()
    for (root, _, files) in walkdir(dir), file in files
        path = joinpath(root, file)
        if occursin(r"\.(so(\.\d+)*|dylib|dll)$"i, file)
            # Skip the other names of a library, linker scripts, and import libraries
            (islink(path) || !is_object_file(path)) && continue
            binary = "lib:$(stem(file))"
        elseif relpath(root, dir) == "bin" && !occursin(NOT_EXECUTABLE, file)
            binary = "exe:$(stem(file))"
        else
            continue
        end
        push!(contents.binaries, binary)
        # The target of a symlink is in the tarball as well, or in another JLL
        (islink(path) || !is_object_file(path)) && continue
        try
            for library in linked_libraries(path)
                is_system_library(library, platform) || push!(contents.links, binary * LINK * stem(library))
            end
        catch err
            @warn "Could not read the links of $(relpath(path, dir))" exception=err
            push!(contents.unparsed, binary)
        end
    end
    return contents
end

# The release that `version` follows: the highest registered one that is not above it, not
# counting build numbers.  A rebuild of a registered version follows that version.
function previous_release(jll, version::VersionNumber)
    registries = Pkg.Registry.reachable_registries()
    isempty(registries) && error("there is no registry")
    releases = [(; version = v, uuid, tree = info.git_tree_sha1)
                for reg in registries for uuid in Pkg.Registry.uuids_from_name(reg, jll)
                for (v, info) in Pkg.Registry.registry_info(reg, reg[uuid]).version_info
                if !info.yanked && Base.thispatch(v) <= Base.thispatch(version)]
    return isempty(releases) ? nothing : argmax(r -> r.version, releases)
end

# The OS version is not always recorded, and not part of what makes platforms differ here
platform_tags(tags) = Dict(k => string(v) for (k, v) in tags
                           if k ∉ ("os_version", "target_os_version", "git-tree-sha1", "download", "lazy"))

# The entry of `entries` for the platform with the tags `wanted`.  Failing that, the only
# one that differs by having more tags or fewer, as BinaryBuilder and BinaryBuilder2 tag
# differently (e.g. `cxxstring_abi`), and a JLL is most at risk when it moves between them.
function matching_entry(entries, wanted)
    i = findfirst(e -> platform_tags(e) == wanted, entries)
    i === nothing || return entries[i]
    same(t, key) = get(t, key, "") == get(wanted, key, "")
    similar = filter(entries) do e
        t = platform_tags(e)
        same(t, "arch") && same(t, "os") && !isempty(t) && (t ⊆ wanted || wanted ⊆ t)
    end
    return length(similar) == 1 ? only(similar) : nothing
end

# The entry for `platform` in the `Artifacts.toml` of `release`, or `nothing`.  `platform` is
# `nothing` for a tarball that serves all platforms, whose entry has no tags.
function released_artifact(name, release, platform)
    server = something(Pkg.pkg_server(), "https://pkg.julialang.org")
    artifacts = mktempdir() do dir
        tarball = Downloads.download("$(server)/package/$(release.uuid)/$(release.tree)", joinpath(dir, "jll.tar.gz"); timeout=60)
        Pkg.PlatformEngines.unpack(tarball, joinpath(dir, "jll"))
        TOML.parsefile(joinpath(dir, "jll", "Artifacts.toml"))
    end
    entries = get(artifacts, name, [])
    entries isa Vector || (entries = [entries])
    wanted = platform === nothing ? Dict{String,String}() : platform_tags(tags(platform))
    return matching_entry(entries, wanted)
end

function released_contents(entry, platform)
    download = first(entry["download"])
    return mktempdir() do dir
        Pkg.PlatformEngines.download_verify_unpack(download["url"], download["sha256"], joinpath(dir, "release"))
        Contents(joinpath(dir, "release"), platform)
    end
end

function summarize(tarball, jll, name, version, platform_name)
    previous, old, new, problem = "", nothing, nothing, ""
    try
        isfile(tarball) || error("the build did not write $(basename(tarball))")
        platform = platform_name == "any" ? nothing : parse(Platform, platform_name)
        new = mktempdir() do dir
            Pkg.PlatformEngines.unpack(tarball, joinpath(dir, "build"))
            Contents(joinpath(dir, "build"), platform)
        end
        release = previous_release("$(jll)_jll", VersionNumber(version))
        if release !== nothing
            previous = string(release.version)
            entry = released_artifact(name, release, platform)
            if entry === nothing
                println("  v$(previous) has no artifact `$(name)` for this platform")
            else
                old = released_contents(entry, platform)
            end
        end
    catch err
        @error "Could not summarize $(tarball)" exception=(err, catch_backtrace())
        problem = replace(first(sprint(showerror, err), 200), r"\s+" => " ")
    end
    return Summary(jll, name, version, platform_name, previous, old, new, problem)
end

# The tarballs in `products`, each with what it holds: `[file, JLL, artifact, version, platform]`
function tarballs(products, listed = get(ENV, "SUMMARIZE_CONTENTS", "true"))
    listed == "true" || return split.(split(listed, "\n"; keepempty = false))
    # BinaryBuilder also packs the logs, as `<name>-logs.v<version>...`
    matches = filter(!isnothing, match.(r"^(\w+)\.v(\d+\.\d+\.\d+)\.(.+)\.tar\.\w+$", readdir(products)))
    return [[m.match, m[1], m[1], m[2], m[3]] for m in matches]
end

function main(products)
    for (file, described...) in tarballs(products)
        println("Summarizing the contents of $(file): ", join(described, " "))
        summary = summarize(joinpath(products, file), String.(described)...)
        write_summary(joinpath(products, replace(file, r"\.tar\.\w+$" => ".contents.toml")), summary)
    end
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS...)
