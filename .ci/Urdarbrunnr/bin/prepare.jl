#!/usr/bin/env julia
# Usage: julia --project=.ci/Urdarbrunnr .ci/Urdarbrunnr/bin/prepare.jl <recipe> <new-version> <output-directory> [<checkout>]
#
# Works out the update of a recipe of the Yggdrasil checkout (by default, this one) to a
# new upstream version, without changing the checkout, and writes into the output directory
#
#   result.json   {"status": "proposed", "name", "recipe", "old_version", "new_version"}, or
#                 {"status": "declined", "reason"} for an update that needs a person
#   update.patch  the change to the recipe's build_tarballs.jl, when proposed
#
# <recipe> is a recipe's name (Zstd) or directory (Z/Zstd).  Exits 0 in both of these
# cases; a nonzero exit means that something here is broken.
#
# This evaluates the recipe, so run it without credentials.

using Urdarbrunnr
using Urdarbrunnr: JSON

# Report to the workflow run's summary page and as an annotation, when in GitHub Actions
function report(level, headline, detail="")
    haskey(ENV, "GITHUB_STEP_SUMMARY") && open(ENV["GITHUB_STEP_SUMMARY"], "a") do io
        println(io, "### ", headline, "\n")
        isempty(detail) || println(io, detail, "\n")
    end
    if haskey(ENV, "GITHUB_ACTIONS")
        escape(s) = replace(s, "%" => "%25", "\r" => "%0D", "\n" => "%0A")
        message = isempty(detail) ? headline : first(split(detail, '\n'))
        println("::$level title=$(replace(escape(headline), "," => "%2C", ":" => "%3A"))::$(escape(message))")
    end
end

function main(args)
    if !(3 <= length(args) <= 4)
        println(stderr, "usage: prepare.jl <recipe> <new-version> <output-directory> [<checkout>]")
        return 1
    end
    name, version, out = args
    root = length(args) == 4 ? args[4] : dirname(dirname(dirname(@__DIR__)))
    what = "$name to $version"
    mkpath(out)
    result(fields) = open(io -> JSON.print(io, fields), joinpath(out, "result.json"), "w")
    try
        update = prepare_update(root, name, version)
        write(joinpath(out, "update.patch"), update.patch)
        result(Dict("status" => "proposed", "name" => update.name, "recipe" => update.recipe,
                    "old_version" => string(update.old_version), "new_version" => string(update.new_version)))
        print(update.patch)
        report("notice", "$what can be updated", "From v$(update.old_version), in `$(update.recipe)`.")
        return 0
    catch err
        if err isa Declined
            println(stderr, "Declined: ", err.msg)
            result(Dict("status" => "declined", "reason" => err.msg))
            report("warning", "Declined: $what needs a person", err.msg)
            return 0
        end
        report("error", "Failed to update $what", sprint(showerror, err))
        rethrow()
    end
end

exit(main(ARGS))
