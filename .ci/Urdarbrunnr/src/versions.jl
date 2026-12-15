"""
    Declined(msg)

Thrown when a requested update is understood but cannot (or should not) be
made automatically: the recipe has a shape Urdarbrunnr does not handle, the
request does not apply to it, or upstream has not published the release.
This is an expected outcome that a person needs to pick up, as opposed to
any other exception, which means something actually broke.
"""
struct Declined <: Exception
    msg::String
end
Base.showerror(io::IO, d::Declined) = print(io, "Declined: ", d.msg)
decline(msg...) = throw(Declined(string(msg...)))

"""
    RequestedVersion(str)

An upstream version as requested, which need not be a valid `VersionNumber`:

- `raw`: the version as upstream writes it, without any leading `v`
  (`"1.2.16.1"`, `"2.46"`, `"9.1.1003"`)
- `version`: its leading (up to three) numeric components as a
  `VersionNumber`, which is what a recipe's `version` gets set to
- `exact`: whether `version` captures all of `raw`; when it does not, a
  recipe needs a version *string* to hold the remainder

Declines strings that do not start with a number, like a commit hash or
`RELEASE.2026-04-14`, and pre-releases (`1.2.3-rc1`), which a recipe would
package as the release itself.
"""
struct RequestedVersion
    raw::String
    version::VersionNumber
    exact::Bool
end
function RequestedVersion(str::AbstractString)
    raw = String(strip(str))
    occursin(r"^[vV]\d", raw) && (raw = raw[2:end])
    m = match(r"^(\d+)(?:\.(\d+))?(?:\.(\d+))?(.*)$"s, raw)
    # A commit hash can start with digits, too
    (m === nothing || occursin(r"^[0-9a-f]{7,40}$", raw) && !occursin(r"^\d+$", raw)) &&
        decline("`$raw` is not a version number that a recipe can be updated to")
    parts = [parse(BigInt, something(m.captures[i], "0")) for i in 1:3]
    all(<=(typemax(UInt32)), parts) ||
        decline("`$raw` has components too large for a recipe's version")
    occursin(r"(?:^|[^a-z])(?:alpha|beta|rc|pre|dev)"i, m.captures[4]) &&
        decline("`$raw` is a pre-release, which would be packaged as $(VersionNumber(parts...))")
    return RequestedVersion(raw, VersionNumber(parts...), isempty(m.captures[4]))
end
RequestedVersion(v::VersionNumber) = RequestedVersion(string(v))
Base.show(io::IO, r::RequestedVersion) = print(io, r.raw)

"The leading (up to three) numeric components of a version-like string, or `nothing`"
function leading_version(str::AbstractString)
    m = match(r"^[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?", str)
    m === nothing && return nothing
    parts = [tryparse(UInt32, something(m.captures[i], "0")) for i in 1:3]
    any(isnothing, parts) && return nothing
    return VersionNumber(parts...)
end
