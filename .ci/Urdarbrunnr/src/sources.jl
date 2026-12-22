"""
    archive_sha256(urls) -> String

Download the source from the first of its (mirror) `urls` that serves it and
return its SHA256 hex digest. Declines when no mirror has it: upstream has
not published the release there (or publishes it under a different name).
"""
archive_sha256(url::AbstractString) = archive_sha256([url])
function archive_sha256(urls::AbstractVector{<:AbstractString})
    missing_from = String[]
    for url in urls
        try
            return mktempdir() do dir
                path = joinpath(dir, "download")
                Downloads.download(url, path)
                bytes2hex(open(sha256, path))
            end
        catch err
            # Only a definitive "no such file" from every mirror is an answer;
            # anything else (timeouts, server errors) is a failure worth retrying
            err isa Downloads.RequestError && err.response.status in (403, 404, 410) || rethrow()
            push!(missing_from, "$url (HTTP $(err.response.status))")
        end
    end
    decline("the source does not exist at $(join(missing_from, ", ")); either the release has " *
            "not been published (there) or the recipe's URL does not fit the new version")
end

"""
    resolve_git_tag(url, current_commit, current_version, requested) -> String

Find the commit SHA for the `requested` version's tag in the remote
repository at `url`, by learning the tag naming scheme from the recipe's
*current* state rather than guessing: find the tag that points at
`current_commit`, locate its version number, and substitute the requested
one in its place. The derived tag must actually exist on the remote — its
commit is returned.

This handles arbitrary prefixes/suffixes (`v1.2.3`, `release-1.2.3`,
`foo_1_2_3`) because everything around the version is preserved verbatim.
"""
function resolve_git_tag(url::AbstractString, current_commit::AbstractString,
                         current_version::VersionNumber, requested::RequestedVersion)
    tags = list_remote_tags(url)
    return derive_tag_commit(tags, current_commit, current_version, requested; repo=url)
end

"""
    list_remote_tags(url) -> Vector{@NamedTuple{tag::String, commit::String}}

All tags in the remote repository at `url`, each mapped to the commit it
points at (using the peeled `^{}` commit for annotated tags).
"""
list_remote_tags(url::AbstractString) =
    parse_ls_remote(readchomp(`git ls-remote --tags $url`))

"Parse `git ls-remote --tags` output into (tag, commit) pairs."
function parse_ls_remote(out::AbstractString)
    plain = Dict{String,String}()
    peeled = Dict{String,String}()
    for line in eachline(IOBuffer(String(out)))
        isempty(line) && continue
        sha, ref = split(line, '\t'; limit=2)
        startswith(ref, "refs/tags/") || continue
        name = String(@view ref[sizeof("refs/tags/")+1:end])
        if endswith(name, "^{}")
            peeled[chopsuffix(name, "^{}")] = sha
        else
            plain[name] = sha
        end
    end
    return [(tag=t, commit=get(peeled, t, plain[t])) for t in sort!(collect(keys(plain)))]
end

"""
    derive_tag_commit(tags, current_commit, current_version, requested; repo) -> String

The pure core of [`resolve_git_tag`](@ref): given the remote's (tag, commit)
pairs, derive the requested version's tag from the current one and return
its commit. Declines with a description when the scheme can't be inferred or
the new tag doesn't exist (yet).

The version within the current tag is the run of numbers (separated by `.`,
`_`, or `-`) that agrees with `current_version`. A JLL's version sometimes
runs ahead of upstream's in its patch number (a recipe at 7.23.1 building the
tag `7.23`), so agreeing on major and minor is enough. The requested version
is then written in its place the same way: with the same separator, and
either as given or with as many components as the current tag has.
"""
function derive_tag_commit(tags::Vector, current_commit::AbstractString,
                           current_version::VersionNumber, requested::RequestedVersion;
                           repo::AbstractString="the repository")
    commit_by_tag = Dict(t.tag => t.commit for t in tags)
    current_tags = [t.tag for t in tags if t.commit == current_commit]
    isempty(current_tags) &&
        decline("no tag in $repo points at the recipe's current commit $current_commit; " *
                "cannot infer the tag naming scheme")

    tried = String[]
    # Maximal runs of numbers joined by one kind of separator, so that the
    # version in `foo2-1.2.3` is `1.2.3`
    runs = [r"\d+(?:\.\d+)*" => ".", r"\d+(?:_\d+)*" => "_", r"\d+(?:-\d+)*" => "-"]
    for exact in (true, false), tag in current_tags, (pattern, sep) in runs, m in eachmatch(pattern, tag)
        numbers = split(m.match, sep)
        before, after = tag[1:m.offset-1], tag[m.offset+length(m.match):end]
        # A lone number within a longer run of another separator is not a version
        length(numbers) == 1 && (occursin(r"\d[._-]$", before) || occursin(r"^[._-]\d", after)) && continue
        agrees(numbers, current_version; exact) || continue
        for new in version_strings(requested, length(numbers))
            candidate = before * replace(new, "." => sep) * after
            candidate == tag && continue
            haskey(commit_by_tag, candidate) && return commit_by_tag[candidate]
            push!(tried, candidate)
        end
    end

    isempty(tried) &&
        decline("the tag(s) pointing at the current commit ($(join(current_tags, ", "))) " *
                "do not contain the current version $current_version; " *
                "cannot infer the tag naming scheme for $repo")
    decline("no tag for version $requested found in $repo; " *
            "tried: $(join(unique(tried), ", ")) " *
            "(derived from $(join(current_tags, ", ")))")
end

# Whether a tag's version `numbers` are those of `v`: all of them when `exact`
# (a missing minor or patch being zero), otherwise only the major and minor
function agrees(numbers, v::VersionNumber; exact::Bool)
    parts = tryparse.(Int, numbers)
    any(isnothing, parts) && return false
    padded = [parts; zeros(Int, max(0, 3 - length(parts)))]
    expected = [v.major, v.minor, v.patch]
    return exact ? padded == expected : length(parts) >= 2 && parts[1:2] == expected[1:2]
end

"""
    version_strings(requested, n) -> Vector{String}

Plausible dotted renderings of the requested version in a tag whose current
version has `n` components, most faithful first: as upstream writes it, then,
when `major.minor.patch` is all of it, cut or padded to `n` components (never
dropping a nonzero component). A version with more to it (`1.2.16.1`) is only
written as given: cut down, it would name another release.
"""
function version_strings(requested::RequestedVersion, n::Integer)
    v = requested.version
    parts = [v.major, v.minor, v.patch]
    strs = [replace(requested.raw, r"[_-]" => ".")]
    requested.exact || return strs
    keep = max(something(findlast(!iszero, parts), 1), min(n, 3))
    push!(strs, join(parts[1:keep], "."))
    n > 3 && push!(strs, join([parts; zeros(Int, n - 3)], "."))
    return unique!(strs)
end
