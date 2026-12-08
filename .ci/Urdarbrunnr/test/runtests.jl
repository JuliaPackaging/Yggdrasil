using Urdarbrunnr
using Urdarbrunnr: RequestedVersion, Declined
using Test

const FIXTURES = joinpath(@__DIR__, "fixtures")
# Recipes are evaluated against a stand-in for BinaryBuilder; see test/fakebb
const FAKEBB = joinpath(@__DIR__, "fakebb")
fake_metadata(path) = recipe_metadata(path; project=FAKEBB)

# Run `f(path)` on a scratch copy of a recipe, given as a fixture's path or as text
function with_recipe(f, recipe::AbstractString; dir="Recipe")
    mktempdir() do root
        path = joinpath(mkpath(joinpath(root, "R", dir)), "build_tarballs.jl")
        write(path, isfile(recipe) ? read(recipe, String) : recipe)
        f(path)
    end
end
const ZSTD = joinpath(FIXTURES, "Z", "Zstd", "build_tarballs.jl")
const LIBGIT = joinpath(FIXTURES, "L", "LibGit", "build_tarballs.jl")
const TAIL = "\nbuild_tarballs(ARGS, name, version, sources, \"\", [], [], [])\n"

declined(f) = try f(); nothing catch err; err isa Declined ? err.msg : rethrow() end

@testset "Urdarbrunnr" begin

@testset "RequestedVersion" begin
    r = RequestedVersion("1.5.7")
    @test (r.raw, r.version, r.exact) == ("1.5.7", v"1.5.7", true)
    @test RequestedVersion(" v9.1.1003 ").raw == "9.1.1003"
    @test RequestedVersion("2.46").version == v"2.46.0" && RequestedVersion("2.46").exact
    @test RequestedVersion("259").version == v"259.0.0"
    # More than a VersionNumber holds
    r = RequestedVersion("1.2.16.1")
    @test (r.version, r.exact) == (v"1.2.16", false)
    @test !RequestedVersion("6.5-20251213").exact
    @test !RequestedVersion("4.3.2p10").exact
    @test RequestedVersion(v"1.2.3").raw == "1.2.3"
    # Not versions at all
    @test_throws Declined RequestedVersion("b4c199c5906ff53368926c2a5839881f41957e7f")
    @test_throws Declined RequestedVersion("1a2b3c4d5e6f")
    @test_throws Declined RequestedVersion("RELEASE.2026-04-14T21-32-45Z")
    @test_throws Declined RequestedVersion("")
    @test RequestedVersion("20260414").version == v"20260414.0.0"
    # Pre-releases, which would be packaged as the release itself
    for pre in ("1.2.3-rc1", "1.2.3rc1", "2.0.0-beta.2", "2.0.0-alpha", "1.0.0.dev0", "3.1-pre", "1.0.0-RC2")
        @test occursin("pre-release", declined(() -> RequestedVersion(pre)))
    end
    @test !RequestedVersion("1.0.2u").exact  # a release
end

@testset "version_spec and bump_version" begin
    spec = Urdarbrunnr.version_spec(read(ZSTD, String))
    @test (spec.current, spec.literal, spec.strings) == (v"1.5.6", true, Symbol[])
    text = bump_version(read(ZSTD, String), RequestedVersion("1.5.7"))
    @test occursin("version = v\"1.5.7\"", text) && !occursin("1.5.6", text)
    @test count(==('\n'), text) == count(==('\n'), read(ZSTD, String))

    # Refuses no-ops and downgrades
    @test occursin("already at", declined(() -> bump_version(read(ZSTD, String), RequestedVersion("1.5.6"))))
    @test occursin("not newer", declined(() -> bump_version(read(ZSTD, String), RequestedVersion("1.5.5"))))
    # ... and versions the recipe has nowhere to write down in full
    @test occursin("no upstream version string", declined(() -> bump_version(read(ZSTD, String), RequestedVersion("1.5.7.1"))))

    # The literal keeps upstream's spelling
    @test occursin("version = v\"2.46\"\n", bump_version("version = v\"2.41\"\n", RequestedVersion("2.46")))

    # A version computed from a version string (as binutils and htslib do)
    binutils = """
        name = "arm_binutils"
        version_string = "2.41"
        version = VersionNumber(version_string)
        """
    spec = Urdarbrunnr.version_spec(binutils)
    @test (spec.current, spec.literal, spec.strings) == (v"2.41.0", false, [:version_string])
    @test bump_version(binutils, RequestedVersion("2.46")) == replace(binutils, "2.41" => "2.46")

    # An upstream version string next to the literal (as alsa does) carries what the literal can't
    alsa = """
        name = "alsa"
        upstream_version = "1.2.15.3"
        version = v"1.2.15"
        tzcode_version = "2024a"
        other = "1.2.15"
        """
    @test Urdarbrunnr.version_spec(alsa).strings == [:upstream_version]
    @test bump_version(alsa, RequestedVersion("1.2.16.1")) ==
        replace(alsa, "\"1.2.15.3\"" => "\"1.2.16.1\"", "v\"1.2.15\"" => "v\"1.2.16\"")
    # ... but a string that doesn't spell the recipe's version is not one (as in Openresty,
    # whose 1.29.2.3 is packaged as v1.29.203)
    @test isempty(Urdarbrunnr.version_spec("upstream_version = \"1.29.2.3\"\nversion = v\"1.29.203\"\n").strings)

    # Out of scope
    @test occursin("computed versions", declined(() -> Urdarbrunnr.version_spec(
        "version = VersionNumber(get(ENV, \"FOO_VERSION\", \"1.0.0\"))\n")))
    @test occursin("no top-level", declined(() -> Urdarbrunnr.version_spec("name = \"Foo\"\n")))
end

@testset "recipe_metadata" begin
    meta = fake_metadata(ZSTD)
    @test (meta.name, meta.version) == ("Zstd", v"1.5.6")
    src = only(meta.sources)
    @test (src.kind, src.hash) == ("archive", "8c29e06cf42aacc1eafc4077ae2ec6c6fcb96a626157e0593d5e82a34fd403c1")
    @test src.urls == ["https://github.com/facebook/zstd/releases/download/v1.5.6/zstd-1.5.6.tar.gz"]

    meta = fake_metadata(LIBGIT)
    @test [s.kind for s in meta.sources] == ["git", "file"]
    @test meta.sources[1].urls == ["https://github.com/example/libgit.git"]

    # BinaryBuilder's own serialization, with mirrors and a directory source
    meta = Urdarbrunnr.parse_metadata("""
        {"name":"Musl","version":"v1.2.5","sources":[{"type":"archive","url":["https://a/musl.tar.gz","https://b/musl.tar.gz"],"hash":"$("a"^64)","unpack_target":""},{"type":"directory","path":"./bundled"}]}
        """)
    @test (meta.name, meta.version) == ("Musl", v"1.2.5")
    @test only(meta.sources).urls == ["https://a/musl.tar.gz", "https://b/musl.tar.gz"]

    # A recipe that does not evaluate reports why
    with_recipe("error(\"boom\")") do path
        @test_throws "boom" fake_metadata(path)
    end
end

@testset "update_recipe!: archive" begin
    with_recipe(ZSTD) do path
        original = read(path, String)
        fetched = []
        fake_hash = urls -> (push!(fetched, urls); "f"^64)
        result = update_recipe!(path, RequestedVersion("1.5.7"); metadata=fake_metadata, archive_hash=fake_hash)
        @test result == (; name="Zstd", old_version=v"1.5.6", new_version=v"1.5.7")
        text = read(path, String)
        @test occursin("version = v\"1.5.7\"", text) && !occursin("v\"1.5.6\"", text)
        @test occursin("\"$("f"^64)\"", text)
        @test !occursin("8c29e06cf42aacc1eafc4077ae2ec6c6fcb96a626157e0593d5e82a34fd403c1", text)
        @test fetched == [["https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-1.5.7.tar.gz"]]
        # Everything else is untouched — same number of lines, script intact
        @test occursin("cd \$WORKSPACE/srcdir/zstd-*/", text)
        @test count(==('\n'), text) == count(==('\n'), original)
        @test fake_metadata(path).version == v"1.5.7"
    end

    # The file is restored when the update is declined or fails
    with_recipe(ZSTD) do path
        original = read(path, String)
        @test_throws Declined update_recipe!(path, RequestedVersion("1.5.6"); metadata=fake_metadata)
        @test_throws Declined update_recipe!(path, RequestedVersion("1.5.7"); metadata=fake_metadata,
                                             archive_hash=urls -> throw(Declined("404")))
        @test_throws "network" update_recipe!(path, RequestedVersion("1.5.7"); metadata=fake_metadata,
                                              archive_hash=urls -> error("network"))
        @test read(path, String) == original
    end
end

@testset "update_recipe!: git + static file source" begin
    with_recipe(LIBGIT) do path
        resolved = []
        fake_commit = (url, commit, cur, new) -> (push!(resolved, (url, commit, cur, new.raw)); "e"^40)
        fake_hash = urls -> error("static FileSource URL should not be re-fetched")
        update_recipe!(path, RequestedVersion("2.4.0"); metadata=fake_metadata, archive_hash=fake_hash, git_commit=fake_commit)
        text = read(path, String)
        @test occursin("version = v\"2.4.0\"", text)
        @test occursin("\"$("e"^40)\"", text)
        @test !occursin("0123456789abcdef0123456789abcdef01234567", text)
        # Static FileSource hash untouched
        @test occursin("aaaabbbbccccddddeeeeffff0000111122223333444455556666777788889999", text)
        @test resolved == [("https://github.com/example/libgit.git",
                            "0123456789abcdef0123456789abcdef01234567", v"2.3.4", "2.4.0")]
    end
end

@testset "update_recipe!: sources however the recipe computes them" begin
    hash_of = urls -> bytes2hex(Urdarbrunnr.sha256(first(urls)))

    # URLs built from other variables, the same download unpacked twice, and an unrelated source (as NodeJS and LibPQ do)
    nodejs = """
        using BinaryBuilder
        name = "NodeJS_20"
        version = v"20.12.2"
        tzcode_version = "2024a"
        url_prefix = "https://nodejs.org/dist/v\$version/node-v\$version"
        sources = [
            ArchiveSource("\$(url_prefix)-linux-x64.tar.gz", "$("1"^64)"; unpack_target = "x86_64-linux-gnu"),
            ArchiveSource("\$(url_prefix)-linux-arm64.tar.gz", "$("2"^64)"; unpack_target = "aarch64-linux-gnu"),
            ArchiveSource("\$(url_prefix)-linux-x64.tar.gz", "$("1"^64)"; unpack_target = "x86_64-linux-musl"),
            ArchiveSource("https://data.iana.org/time-zones/releases/tzcode\$(tzcode_version).tar.gz", "$("3"^64)"),
            DirectorySource("./bundled"),
        ]
        """ * TAIL
    with_recipe(nodejs) do path
        fetched = String[]
        update_recipe!(path, RequestedVersion("20.18.2"); metadata=fake_metadata,
                       archive_hash=urls -> (append!(fetched, urls); hash_of(urls)))
        # Each download is only fetched once
        @test fetched == ["https://nodejs.org/dist/v20.18.2/node-v20.18.2-linux-x64.tar.gz",
                          "https://nodejs.org/dist/v20.18.2/node-v20.18.2-linux-arm64.tar.gz"]
        text = read(path, String)
        @test count(hash_of(fetched[1:1]), text) == 2 && !occursin("1"^64, text) && !occursin("2"^64, text)
        @test occursin("3"^64, text)
    end

    # Mirrors and a version string (as Musl and binutils do)
    mirrored = """
        using BinaryBuilder
        name = "arm_binutils"
        version_string = "2.41"
        version = VersionNumber(version_string)
        mirrors(path) = ["https://ftp.gnu.org/gnu/\$path", "https://mirror.example/gnu/\$path"]
        sources = [ArchiveSource(mirrors("binutils/binutils-\$(version_string).tar.xz"), "$("1"^64)")]
        """ * TAIL
    with_recipe(mirrored) do path
        update_recipe!(path, RequestedVersion("2.46"); metadata=fake_metadata, archive_hash=urls -> begin
            @test urls == ["https://ftp.gnu.org/gnu/binutils/binutils-2.46.tar.xz", "https://mirror.example/gnu/binutils/binutils-2.46.tar.xz"]
            "f"^64
        end)
        @test occursin("version_string = \"2.46\"", read(path, String)) && occursin("f"^64, read(path, String))
    end

    # A four-component upstream version (as alsa has)
    alsa = """
        using BinaryBuilder
        name = "alsa"
        upstream_version = "1.2.15.3"
        version = v"1.2.15"
        sources = [ArchiveSource("https://www.alsa-project.org/files/pub/lib/alsa-lib-\$(upstream_version).tar.bz2", "$("1"^64)")]
        """ * TAIL
    with_recipe(alsa) do path
        result = update_recipe!(path, RequestedVersion("1.2.16.1"); metadata=fake_metadata, archive_hash=urls -> begin
            @test urls == ["https://www.alsa-project.org/files/pub/lib/alsa-lib-1.2.16.1.tar.bz2"]
            "f"^64
        end)
        @test result.new_version == v"1.2.16"
        @test occursin("upstream_version = \"1.2.16.1\"\nversion = v\"1.2.16\"", read(path, String))
    end
end

@testset "update_recipe!: declines what it can't derive" begin
    no_fetch = urls -> error("archive_hash should not be reached")
    update(text, version) = with_recipe(text) do path
        msg = declined(() -> update_recipe!(path, RequestedVersion(version); metadata=fake_metadata, archive_hash=no_fetch))
        @test read(path, String) == text
        msg
    end
    # The version is baked into the URL as a literal (as in Yggdrasil's LibRaw), so bumping
    # `version` re-renders the same URL and touches no source. That is a spurious update and
    # must not become a version-only PR.
    @test occursin("changed no source", update("""
        using BinaryBuilder
        name = "LibRaw"
        version = v"0.20.2"
        sources = [ArchiveSource("https://www.libraw.org/data/LibRaw-0.20.2.tar.gz", "$("1"^64)")]
        """ * TAIL, "0.22.1"))
    # The hash lives somewhere other than the recipe's text
    @test occursin("not a literal", update("""
        using BinaryBuilder
        name = "Foo"
        version = v"1.0.0"
        hashes = Dict(:x => "$("1"^32)" * "$("1"^32)")
        sources = [ArchiveSource("https://example.com/foo-\$version.tar.gz", hashes[:x])]
        """ * TAIL, "1.0.1"))
    # The version that gets built is not the one the recipe's text sets
    @test occursin("set by something else", update("""
        using BinaryBuilder
        name = "Foo"
        version = v"1.0.0"
        sources = [ArchiveSource("https://example.com/foo-\$version.tar.gz", "$("1"^64)")]
        build_tarballs(ARGS, name, v"1.0.0", sources, "", [], [], [])
        """, "1.0.1"))
end

@testset "archive_sha256" begin
    mktempdir() do dir
        write(joinpath(dir, "foo.tar.gz"), "contents")
        expected = bytes2hex(Urdarbrunnr.sha256("contents"))
        @test archive_sha256("file://$dir/foo.tar.gz") == expected
    end
end

@testset "parse_ls_remote" begin
    tags = Urdarbrunnr.parse_ls_remote("""
        $("1"^40)\trefs/tags/v1.5.6
        $("2"^40)\trefs/tags/v1.5.7
        $("3"^40)\trefs/tags/v2.0.0
        $("4"^40)\trefs/tags/v2.0.0^{}
        $("5"^40)\trefs/heads/not-a-tag
        """)
    @test tags == [(tag="v1.5.6", commit="1"^40),
                   (tag="v1.5.7", commit="2"^40),
                   (tag="v2.0.0", commit="4"^40)]  # peeled commit wins for annotated tags
    @test Urdarbrunnr.parse_ls_remote("") == []
end

@testset "derive_tag_commit" begin
    derive(tags, commit, cur, new) = Urdarbrunnr.derive_tag_commit(tags, commit, cur, RequestedVersion(new))
    mktags(pairs...) = [(tag=String(t), commit=String(c)) for (t, c) in pairs]

    # Plain v-prefix scheme
    tags = mktags("v1.5.6" => "a"^40, "v1.5.7" => "b"^40)
    @test derive(tags, "a"^40, v"1.5.6", "1.5.7") == "b"^40

    # Bare version tags
    tags = mktags("1.5.6" => "a"^40, "1.5.7" => "b"^40)
    @test derive(tags, "a"^40, v"1.5.6", "1.5.7") == "b"^40

    # Arbitrary prefix is preserved verbatim
    tags = mktags("release-1.2.3" => "a"^40, "release-1.2.4" => "b"^40,
                  "v1.2.4" => "c"^40)  # decoy in a different scheme
    @test derive(tags, "a"^40, v"1.2.3", "1.2.4") == "b"^40
    # ... as are other numbers around the version
    tags = mktags("lib2-1.2.3-1" => "a"^40, "lib2-1.2.4-1" => "b"^40, "lib3-1.2.3-1" => "c"^40)
    @test derive(tags, "a"^40, v"1.2.3", "1.2.4") == "b"^40

    # Underscore separators
    tags = mktags("FOO_1_2_3" => "a"^40, "FOO_1_2_4" => "b"^40)
    @test derive(tags, "a"^40, v"1.2.3", "1.2.4") == "b"^40

    # Two-component tags for patch-zero versions, in both directions
    tags = mktags("v2.1" => "a"^40, "v2.2" => "b"^40, "v2.2.1" => "c"^40)
    @test derive(tags, "a"^40, v"2.1.0", "2.2.0") == "b"^40
    @test derive(tags, "a"^40, v"2.1.0", "2.2") == "b"^40
    @test derive(tags, "a"^40, v"2.1.0", "2.2.1") == "c"^40
    # ... and single-component ones
    tags = mktags("v259" => "a"^40, "v259.5" => "b"^40, "v260" => "c"^40)
    @test derive(tags, "a"^40, v"259.0.0", "259.5") == "b"^40
    @test derive(tags, "a"^40, v"259.0.0", "260") == "c"^40

    # Four-component upstream versions
    tags = mktags("v1.2.15.3" => "a"^40, "v1.2.16.1" => "b"^40)
    @test derive(tags, "a"^40, v"1.2.15", "1.2.16.1") == "b"^40
    # ... which are never cut down to another release's tag
    tags = mktags("v1.2.15" => "a"^40, "v1.2.16" => "b"^40)
    @test endswith(declined(() -> derive(tags, "a"^40, v"1.2.15", "1.2.16.1")), "tried: v1.2.16.1 (derived from v1.2.15)")

    # A recipe whose patch number has run ahead of upstream's (as Mongoose's and Thrift's had)
    tags = mktags("7.23" => "a"^40, "7.24" => "b"^40)
    @test derive(tags, "a"^40, v"7.23.1", "7.24") == "b"^40
    tags = mktags("v0.21.0" => "a"^40, "v0.24.0" => "b"^40, "v0.24.1" => "c"^40)
    @test derive(tags, "a"^40, v"0.21.1", "0.24.0") == "b"^40
    # ... which never borrows the tag's own patch number
    tags = mktags("v1.2.5" => "a"^40, "v1.3.5" => "b"^40)
    @test occursin("tried: v1.3.0", declined(() -> derive(tags, "a"^40, v"1.2.7", "1.3.0")))

    # Current commit isn't tagged at all
    tags = mktags("v1.0.0" => "a"^40)
    @test occursin("cannot infer the tag naming scheme", declined(() -> derive(tags, "f"^40, v"1.0.0", "1.1.0")))

    # Current tag doesn't contain the current version
    tags = mktags("some-random-tag" => "a"^40, "v3.0.0" => "a"^40)
    @test occursin("do not contain the current version", declined(() -> derive(tags, "a"^40, v"1.0.0", "1.1.0")))

    # The new version simply isn't tagged yet
    tags = mktags("v1.0.0" => "a"^40)
    @test endswith(declined(() -> derive(tags, "a"^40, v"1.0.0", "1.1.0")), "tried: v1.1.0 (derived from v1.0.0)")
end

@testset "find_recipe" begin
    @test find_recipe(FIXTURES, "Zstd") == ZSTD
    @test find_recipe(FIXTURES, "zstd") == ZSTD
    @test find_recipe(FIXTURES, "Zstd_jll", RequestedVersion("1.5.7")) == ZSTD
    @test_throws Declined find_recipe(FIXTURES, "NoSuchProject")

    mktempdir() do root
        recipe(parts...) = (touch(joinpath(mkpath(joinpath(root, parts...)), "build_tarballs.jl")); joinpath(root, parts..., "build_tarballs.jl"))
        node20 = recipe("N", "NodeJS", "NodeJS_20")
        recipe("N", "NodeJS", "NodeJS_22")
        mkpath(joinpath(root, "O", "OpenSSL"))
        touch(joinpath(root, "O", "OpenSSL", "common.jl"))
        ssl30, ssl35, ssl3 = recipe("O", "OpenSSL", "OpenSSL@3.0"), recipe("O", "OpenSSL", "OpenSSL@3.5"), recipe("O", "OpenSSL", "OpenSSL@3")
        recipe("D", "Dup"); recipe("E", "Group", "Dup")
        mkpath(joinpath(root, ".git", "Zstd"))

        # Recipes grouped with their relatives
        @test find_recipe(root, "NodeJS_20_jll", RequestedVersion("20.18.2")) == node20
        @test occursin("no recipe named nodejs", declined(() -> find_recipe(root, "NodeJS")))
        # One recipe per release series
        @test find_recipe(root, "OpenSSL", RequestedVersion("3.5.7")) == ssl35
        @test find_recipe(root, "OpenSSL_jll", RequestedVersion("3.0.20")) == ssl30
        @test find_recipe(root, "OpenSSL", RequestedVersion("3.50.1")) == ssl3
        @test occursin("none of which 4.1.1 belongs to", declined(() -> find_recipe(root, "OpenSSL", RequestedVersion("4.1.1"))))
        @test occursin("a version is needed", declined(() -> find_recipe(root, "OpenSSL")))
        @test occursin("multiple recipes", declined(() -> find_recipe(root, "Dup")))
    end
end

@testset "check_same_series" begin
    check(dir, current, requested) = declined(() ->
        Urdarbrunnr.check_same_series(joinpath("X", dir, "build_tarballs.jl"), current, RequestedVersion(requested)))
    # A recipe named for its major version stays on it
    @test occursin("different major version", check("Qt5Base", v"5.15.3", "6.12.1"))
    @test occursin("different major version", check("NodeJS_20", v"20.12.2", "22.23.4"))
    @test occursin("different major version", check("Soup3", v"3.6.0", "4.0.0"))
    @test check("NodeJS_20", v"20.12.2", "20.18.2") === nothing
    @test check("Qt65Compat", v"6.10.2", "6.11.2") === nothing
    # Any other recipe may cross major versions
    @test check("Wasmtime", v"49.0.1", "50.0.2") === nothing
    @test check("bzip2", v"1.0.8", "2.0.0") === nothing
    @test check("OpenSSL@3.5", v"3.5.6", "3.5.7") === nothing
    @test check("OpenSSL@3", v"3.5.6", "3.6.0") === nothing
    # A recipe kept per release series stays in it, however it was named
    @test occursin("the 3.0 series", check("OpenSSL@3.0", v"3.0.19", "3.5.7"))
    @test occursin("the 3.0 series", check("OpenSSL@3.0", v"3.0.19", "3.01.1"))
end

@testset "branch_name and proposes" begin
    @test Urdarbrunnr.branch_name(joinpath("Z", "Zstd", "build_tarballs.jl")) == "urdarbrunnr/zstd"
    @test Urdarbrunnr.branch_name(joinpath("O", "OpenSSL", "OpenSSL@3.5", "build_tarballs.jl")) == "urdarbrunnr/openssl-3.5"
    @test Urdarbrunnr.branch_name(joinpath("N", "NodeJS", "NodeJS_20", "build_tarballs.jl")) == "urdarbrunnr/nodejs_20"

    proposes(title, v) = Urdarbrunnr.proposes(title, RequestedVersion(v))
    @test proposes("[Zstd] Update to v1.5.7", "1.5.7")
    @test proposes("[Zstd] Update to 1.5.7", "v1.5.7")
    @test !proposes("[Zstd] Update to v1.5.6", "1.5.7")
    @test !proposes("[Zstd] Update to v1.5.70", "1.5.7")
    @test !proposes("[Zstd] Update to v1.5.7.1", "1.5.7")
    @test !proposes("[Zstd] Update to v11.5.7", "1.5.7")
    @test proposes("[alsa] Update to v1.2.16.1.", "1.2.16.1")
end

@testset "find_recipe by directory" begin
    recipe = find_recipe(FIXTURES, "Z/Zstd")
    @test recipe == joinpath(FIXTURES, "Z", "Zstd", "build_tarballs.jl")
    @test find_recipe(FIXTURES, "/Z/Zstd/") == recipe
    @test occursin("no recipe at", declined(() -> find_recipe(FIXTURES, "Z/Nope")))
    for bad in ("../Z/Zstd", "Z/../Zstd", "Z/Zstd/a/b", "Z/.git", "Z/Zs td")
        @test occursin("not the directory of a recipe", declined(() -> find_recipe(FIXTURES, bad)))
    end
end

@testset "prepare_update" begin
    mktempdir() do root
        git(args...) = run(pipeline(`git -C $root -c user.name=t -c user.email=t@example.com $(collect(args))`; stdout=devnull, stderr=devnull))
        recipe = joinpath(mkpath(joinpath(root, "Z", "Zstd")), "build_tarballs.jl")
        original = read(ZSTD, String)
        write(recipe, original)
        git("init", "-b", "master"); git("add", "-A"); git("commit", "-m", "recipes")
        new_hash = "f" ^ 64
        withenv("URDARBRUNNR_RECIPE_PROJECT" => FAKEBB) do
            update = prepare_update(root, "Z/Zstd", "1.5.7"; archive_hash=_ -> new_hash)
            @test update.recipe == joinpath("Z", "Zstd")
            @test (update.name, update.new_version) == ("Zstd", v"1.5.7")
            @test occursin("+++ b/Z/Zstd/build_tarballs.jl", update.patch)
            @test occursin("+version = v\"1.5.7\"", update.patch)
            @test occursin(new_hash, update.patch)
            # The checkout is left as it was, and the patch applies to it
            @test read(recipe, String) == original
            @test isempty(readchomp(`git -C $root status --porcelain`))
            patch = joinpath(root, "update.patch")
            write(patch, update.patch)
            git("apply", "--index", patch)
            @test occursin(new_hash, read(recipe, String))
            git("reset", "--hard")

            @test occursin("already at", declined(() -> prepare_update(root, "Zstd", update.old_version)))
            @test read(recipe, String) == original
        end
    end
end

end
