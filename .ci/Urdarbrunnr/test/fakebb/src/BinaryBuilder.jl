# A stand-in for BinaryBuilder with just enough of its recipe-facing API for
# a simple `build_tarballs.jl` to evaluate and answer `--meta-json`, so the
# tests exercise the real subprocess plumbing without BinaryBuilder's
# installation and load time.
module BinaryBuilder

export ArchiveSource, FileSource, GitSource, DirectorySource, build_tarballs,
       supported_platforms, LibraryProduct, ExecutableProduct, Dependency

struct Source
    type::String
    url::Union{String,Vector{String}}
    hash::String
end
ArchiveSource(url, hash; kwargs...) = Source("archive", url, hash)
FileSource(url, hash, args...; kwargs...) = Source("file", url, hash)
GitSource(url, hash; kwargs...) = Source("git", url, hash)
DirectorySource(path; kwargs...) = Source("directory", path, "")

struct Dependency end
supported_platforms(; kwargs...) = String[]
LibraryProduct(args...; kwargs...) = nothing
ExecutableProduct(args...; kwargs...) = nothing

json(s::AbstractString) = repr(String(s))  # close enough to JSON for plain ASCII
json(v::Vector) = "[" * join(json.(v), ",") * "]"
json(s::Source) = s.type == "directory" ? """{"type":"directory","path":$(json(s.url))}""" :
    """{"type":$(json(s.type)),"url":$(json(s.url)),"hash":$(json(s.hash))}"""

function build_tarballs(ARGS, name, version::VersionNumber, sources, args...; kwargs...)
    for arg in ARGS
        startswith(arg, "--meta-json=") || continue
        open(chopprefix(arg, "--meta-json="), "a") do io
            println(io, """{"name":$(json(name)),"version":"v$version","sources":$(json(collect(sources)))}""")
        end
    end
end

end # module
