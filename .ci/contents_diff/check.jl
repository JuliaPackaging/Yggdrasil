# Compare the summaries that the build jobs of a project wrote (see `summarize.jl`), print
# the result, annotate the Buildkite build with it, and fail if contents were lost.
#
#     julia check.jl <project> <directory with the summaries> [--allow-drop]

include("contents.jl")

function annotate(project, style, message)
    haskey(ENV, "BUILDKITE") || return
    # One context per project, so that a retry replaces its annotation
    context = "contents-$(replace(project, r"[^A-Za-z0-9_-]" => "-"))"
    try
        open(io -> write(io, message), `buildkite-agent annotate --style $(style) --context $(context)`, "w", stdout)
    catch err
        @error "Unable to annotate" exception=err
    end
end

function main(project, dir, flags...)
    paths = [joinpath(root, f) for (root, _, files) in walkdir(dir) for f in files if endswith(f, ".contents.toml")]
    summaries = sort!(read_summary.(paths); by = s -> (s.jll, s.name, s.platform))
    if isempty(summaries)
        message = "**$(project)**: no build summarized its contents, so they were not compared with the previous release."
        println(message)
        annotate(project, "warning", message)
        return 0
    end

    # A project can build several JLLs, and a JLL can have several artifacts per platform
    reports = [report(project, filter(s -> (s.jll, s.name) == artifact, summaries); allow_drop = "--allow-drop" in flags)
               for artifact in unique((s.jll, s.name) for s in summaries)]
    for (; result) in reports, (title, findings) in pairs(result)
        println("--- $(title): $(length(findings))")
        foreach(println, describe(findings))
    end
    messages = [r.message for r in reports if r.message !== nothing]
    if !isempty(messages)
        style = first(s for s in ("error", "warning", "info") if any(r -> r.message !== nothing && r.style == s, reports))
        println("+++ Report")
        println(join(messages, "\n\n"))
        annotate(project, style, join(messages, "\n\n"))
    end
    return any(r -> r.failed, reports) ? 1 : 0
end

exit(main(ARGS...))
