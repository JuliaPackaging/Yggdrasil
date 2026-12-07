# Compare the platforms of a project's `meta.json` with those of the previous release of
# its JLL, see `.ci/platform_diff.jl`.
#
#     julia platform_diff.jl <project> <meta.json> <platform-diff.json>
#
# Prints what to tell a human about a difference, if there is one, after a line with the
# style to tell it in.

using BinaryBuilder
using BinaryBuilder: JSON
using Base.BinaryPlatforms

include(joinpath(dirname(@__DIR__), "platform_diff.jl"))

function main(project, meta_path, diff_path)
    objs = [JSON.parse(line; dicttype=Dict) for line in eachline(meta_path) if !isempty(strip(line))]
    merged = BinaryBuilder.merge_json_objects(objs)
    BinaryBuilder.cleanup_merged_object!(merged)

    diff = try_platform_diff(merged["name"], string(merged["version"]), triplet.(merged["platforms"]))
    write_platform_diff(diff_path, project, [diff])
    message = platform_diff_message(project, diff)
    if message !== nothing
        println(platform_diff_style(diff))
        print(message)
    end
end

main(ARGS...)
