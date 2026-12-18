# Compare what a build's tarballs contain with the JLL's previous release.
#
# A build that can't find an optional dependency usually goes on without it and succeeds.
# Declared products don't reveal that: a plugin that isn't built is not a declared product,
# and a library that lost a feature still exists.  The previous release does: it tells what
# there should be.
#
# Only names are compared: those of the libraries, of the executables, and of the libraries
# that each of them links.  They are reduced to what the platforms have in common, see
# `stem()`.  Headers, data, static libraries, symbols and file sizes are not looked at.
#
# This file only uses standard libraries; `summarize.jl` reads the tarballs.

using TOML

# A binary is `lib:<stem>` or `exe:<stem>`, a link `<binary> -> <stem>`.
const LINK = " -> "
binary_of(link) = first(split(link, LINK))

"""
    stem(path)

The name of a library or executable without what depends on its platform or version:
`libfoo.so.1.2`, `libfoo.1.dylib` and `libfoo-1.dll` are all `foo`.  Digits that are part
of the name (`lz4`, `bz2`) stay.
"""
function stem(path)
    s = lowercase(basename(path))
    s = replace(s, r"\.exe$" => "")
    s = replace(s, r"\.(so(\.\d+)*|dylib|dll)$" => "")
    # Extension modules of Python, e.g. `_foo.cpython-310-x86_64-linux-gnu.so`
    s = replace(s, r"\.(cpython-|pypy|cp\d|abi3).*$" => "")
    s = replace(s, r"^(lib|cyg|msys-)" => "")
    s = replace(s, r"-(x64|x86|arm64)$" => "")
    return replace(s, r"([-_.]v?\d+(\.\d+)*)+$" => "")
end

struct Contents
    binaries::Set{String}
    links::Set{String}
    unparsed::Set{String}  # binaries whose links could not be read
end
Contents() = Contents(Set{String}(), Set{String}(), Set{String}())

to_dict(c::Contents) = Dict(string(f) => sort!(collect(getfield(c, f))) for f in fieldnames(Contents))
Contents(d::AbstractDict) = Contents((Set{String}(d[string(f)]) for f in fieldnames(Contents))...)

# What `summarize.jl` reports about the build for one platform
struct Summary
    jll::String                     # without `_jll`
    name::String                    # of the artifact in the JLL's `Artifacts.toml`
    version::String
    platform::String
    previous::String                # version of the previous release, empty if there is none
    old::Union{Contents,Nothing}    # `nothing` if there is nothing to compare with ...
    new::Union{Contents,Nothing}
    problem::String                 # ... and why, if that is not as it should be
end

function write_summary(path, s::Summary)
    d = Dict{String,Any}("jll" => s.jll, "name" => s.name, "version" => s.version, "platform" => s.platform,
                         "previous" => s.previous, "problem" => s.problem)
    s.old === nothing || (d["old"] = to_dict(s.old))
    s.new === nothing || (d["new"] = to_dict(s.new))
    open(io -> TOML.print(io, d; sorted=true), path, "w")
end

function read_summary(path)
    d = TOML.parsefile(path)
    contents(key) = haskey(d, key) ? Contents(d[key]) : nothing
    return Summary(d["jll"], d["name"], d["version"], d["platform"], d["previous"],
                   contents("old"), contents("new"), d["problem"])
end

# Whether `binary` still gets at `library` by way of other libraries in the tarball, e.g. because
# it isn't overlinked anymore
function links_indirectly(contents, binary, library)
    seen, queue = Set([String(binary)]), [String(binary)]
    while !isempty(queue)
        prefix = popfirst!(queue) * LINK
        for link in contents.links
            startswith(link, prefix) || continue
            target = chopprefix(link, prefix)
            target == library && return true
            next = "lib:$(target)"
            next ∈ seen || (push!(seen, next); push!(queue, next))
        end
    end
    return false
end

# What `old` has and `new` lacks.  `foo16` is not lost if there is a `foo17` instead.
function lost(old, new)
    nameonly(x) = replace(x, r"\d+" => "")
    gained = Set(nameonly(x) for x in new if x ∉ old)
    return [x for x in old if x ∉ new && nameonly(x) ∉ gained]
end

function lost(old::Contents, new::Contents)
    binaries = lost(old.binaries, new.binaries)
    # The links of a binary that is gone, or that could not be read, say nothing more
    links = filter(lost(old.links, new.links)) do link
        binary, library = split(link, LINK)
        binary ∈ new.binaries && binary ∉ new.unparsed && !links_indirectly(new, binary, library)
    end
    return vcat(binaries, links)
end

has(c::Contents, x) = x ∈ c.binaries || x ∈ c.links

# Which platforms miss what: item => platforms
const Findings = Dict{String,Vector{String}}
add!(findings::Findings, item, platform) = push!(get!(findings, item, String[]), platform)

"""
    compare(summaries)

Compare the builds of one JLL for its platforms.  Returns

* `partial`: what platforms lost although others still have it.  Hardly ever intended.
* `total`: what platforms lost and no other has either.  Often a change of upstream.
* `gaps`: the binaries that most platforms have but some lack, and that this build
  introduces: those platforms, or the binary, are new.
* `known_gaps`: the same, but the previous release lacked them already.
"""
function compare(summaries)
    partial, total, gaps, known_gaps = Findings(), Findings(), Findings(), Findings()
    built = filter(s -> s.new !== nothing, summaries)
    for s in built
        s.old === nothing && continue
        for x in lost(s.old, s.new)
            elsewhere = any(o -> o !== s && has(o.new, x), built)
            add!(elsewhere ? partial : total, x, s.platform)
        end
    end
    # With few platforms, "most" means nothing
    length(built) < 4 && return (; partial, total, gaps, known_gaps)
    for x in union((s.new.binaries for s in built)...)
        missing_on = filter(s -> x ∉ s.new.binaries, built)
        4 * length(missing_on) > length(built) && continue
        for s in missing_on
            # Already reported as lost, or only renamed
            s.old !== nothing && x ∈ s.old.binaries && continue
            # It isn't known whether the previous release had it
            isempty(s.problem) || continue
            known = s.old !== nothing && any(o -> o.old !== nothing && x ∈ o.old.binaries, built)
            add!(known ? known_gaps : gaps, x, s.platform)
        end
    end
    return (; partial, total, gaps, known_gaps)
end

# In the commit message, this lets platforms lose contents
const DROP_CONTENTS_COOKIE = "[drop contents]"

function some(items, limit)
    list = join(("`$(x)`" for x in first(items, limit)), ", ")
    return length(items) > limit ? "$(list) and $(length(items) - limit) more" : list
end

# One line for all that is missing on the same platforms: the binaries, and the links of each binary
function describe(findings::Findings; limit = typemax(Int))
    groups = Dict{Tuple{String,Vector{String}},Vector{String}}()
    for (x, platforms) in findings
        what = occursin(LINK, x) ? "link of $(binary_of(x))" : startswith(x, "lib:") ? "library" : "executable"
        push!(get!(groups, (what, sort(platforms)), String[]), x)
    end
    return map(sort!(collect(groups); by = first)) do ((what, platforms), items)
        names = some(sort!([last(split(x, r" -> |^(lib|exe):")) for x in items]), limit)
        if startswith(what, "link of ")
            binary = last(split(what, ":"; limit=2))
            "`$(binary)` does not link $(names) on $(some(platforms, limit))"
        else
            "$(what) $(names) on $(some(platforms, limit))"
        end
    end
end

# How to report a comparison: the style of the annotation and its text, or `nothing` if
# there is nothing to tell, and whether it is an error
function report(project, summaries; allow_drop = false)
    result = compare(summaries)
    problems = Findings()
    for s in summaries
        isempty(s.problem) || add!(problems, s.problem, s.platform)
    end
    failed = !isempty(result.partial) && !allow_drop
    lines = String[]
    function section(title, findings)
        isempty(findings) && return
        push!(lines, title, "")
        bullets = describe(findings; limit = 6)
        append!(lines, "- " .* first(bullets, 20))
        length(bullets) > 20 && push!(lines, "- and $(length(bullets) - 20) more, see the log")
        push!(lines, "")
    end
    section("Lost on some platforms, while others still have it:", result.partial)
    if !isempty(result.partial)
        push!(lines, allow_drop ? "`$(DROP_CONTENTS_COOKIE)` in the commit message allows this." : """
            Most likely the build did not find a dependency there and went on without it: look for \
            it in the build log, and check that the dependency's version has that platform. If the \
            loss is intended, put `$(DROP_CONTENTS_COOKIE)` into the commit message.""", "")
    end
    section("Lost on every platform that had it:", result.total)
    section("Missing on a few platforms only:", result.gaps)
    if !isempty(problems)
        push!(lines, "Not compared:", "")
        append!(lines, ["- $(some(sort(ps), 6)): $(problem)" for (problem, ps) in sort!(collect(problems); by = first)], "")
    end
    isempty(lines) && return (; result, failed, style = "success", message = nothing)
    previous = sort!(unique(s.previous for s in summaries if !isempty(s.previous)))
    (; jll, name, version) = first(summaries)
    artifact = jll == name ? "" : ", artifact `$(name)`"
    pushfirst!(lines, "**$(project)**: contents of `$(jll)_jll` v$(version)$(artifact)" *
               (isempty(previous) ? "" : " compared with v$(join(previous, ", v"))"), "")
    style = failed ? "error" : !all(isempty, (result.partial, result.total, problems)) ? "warning" : "info"
    return (; result, failed, style, message = join(lines, "\n"))
end
