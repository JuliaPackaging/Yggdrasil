# Run with the BinaryBuilder project, which has ObjectFile:
#
#     julia --project=.ci/bb1_project .ci/contents_diff/test/runtests.jl

using Test
include("../summarize.jl")

const CHECK = joinpath(dirname(@__DIR__), "check.jl")
const FIXTURES = joinpath(@__DIR__, "fixtures")

contents(xs...) = Contents(Set(filter(!contains(LINK), xs)), Set(filter(contains(LINK), xs)), Set{String}())
summary_of(platform, old, new; problem = "") =
    Summary("Foo", "Foo", "1.1.0", platform, old === nothing && isempty(problem) ? "" : "1.0.0+0", old, new, problem)

@testset "stem" begin
    for file in ("libfoo.so", "libfoo.so.1.2.3", "libfoo.1.dylib", "libfoo-1.dll", "foo.exe", "bin/foo",
                 "libfoo-1.0-0.dll", "libfoo-3_5.so.34", "libfoo-3-x64.dll", "foo.cpython-310-x86_64-linux-gnu.so")
        @test stem(file) == "foo"
    end
    @test stem("liblz4.so.1") == stem("liblz4.dll") == "lz4"
end

@testset "system libraries" begin
    linux, macos, windows = Platform("x86_64", "linux"), Platform("x86_64", "macos"), Platform("x86_64", "windows")
    @test is_system_library("libc.so.6", linux)
    @test is_system_library("ld-linux-x86-64.so.2", linux)
    @test is_system_library("libstdc++.so.6", linux)
    @test !is_system_library("libz.so.1", linux)
    @test is_system_library("/usr/lib/libSystem.B.dylib", macos)
    @test is_system_library("/System/Library/Frameworks/Metal.framework/Versions/A/Metal", macos)
    @test !is_system_library("@rpath/libz.1.dylib", macos)
    @test is_system_library("KERNEL32.dll", windows)
    @test is_system_library("libgcc_s_seh-1.dll", windows)
    @test !is_system_library("libz.dll", windows)
    @test !is_system_library("libz.so.1", nothing)
end

@testset "tarballs and platforms" begin
    mktempdir() do dir
        touch.(joinpath.(dir, ["Foo.v1.2.3.x86_64-linux-gnu-cxx11.tar.gz", "Foo-logs.v1.2.3.x86_64-linux-gnu-cxx11.tar.gz",
                               "Foo.v1.2.3.any.tar.xz", "Foo.v1.2.3.x86_64-linux-gnu-cxx11.meta.json"]))
        @test tarballs(dir, "true") == [["Foo.v1.2.3.any.tar.xz", "Foo", "Foo", "1.2.3", "any"],
                                        ["Foo.v1.2.3.x86_64-linux-gnu-cxx11.tar.gz", "Foo", "Foo", "1.2.3", "x86_64-linux-gnu-cxx11"]]
        # BinaryBuilder2: the scheduler tells what the archives are
        @test tarballs(dir, "sha1:ab-sha1:cd-artifact.tar.zst GCC LibFoo 1.2.3 x86_64-linux-gnu\nsha1:ab-sha1:ef-artifact.tar.zst Bar Bar 2.0.0 any\n") ==
              [["sha1:ab-sha1:cd-artifact.tar.zst", "GCC", "LibFoo", "1.2.3", "x86_64-linux-gnu"], ["sha1:ab-sha1:ef-artifact.tar.zst", "Bar", "Bar", "2.0.0", "any"]]
    end

    wanted(triplet) = platform_tags(tags(parse(Platform, triplet)))
    linux = Dict("arch" => "x86_64", "os" => "linux", "libc" => "glibc", "git-tree-sha1" => "1")
    musl = Dict("arch" => "x86_64", "os" => "linux", "libc" => "musl", "git-tree-sha1" => "2")
    macos = Dict("arch" => "aarch64", "os" => "macos", "os_version" => "20.0.0", "git-tree-sha1" => "3")
    cross = merge(linux, Dict("target_arch" => "aarch64", "target_os" => "linux", "target_libc" => "glibc", "git-tree-sha1" => "4"))
    @test matching_entry([linux, musl, macos], wanted("x86_64-linux-musl")) === musl
    @test matching_entry([linux, musl, macos], wanted("aarch64-apple-darwin")) === macos
    @test matching_entry([linux, musl, macos], wanted("aarch64-linux-gnu")) === nothing
    @test matching_entry([linux, cross], wanted("x86_64-linux-gnu-target_arch+aarch64-target_libc+glibc-target_os+linux")) === cross
    @test matching_entry([linux, cross], wanted("x86_64-linux-gnu")) === linux
    # BinaryBuilder tags the C++ string ABI, BinaryBuilder2 doesn't
    cxx11, cxx03 = merge(linux, Dict("cxxstring_abi" => "cxx11")), merge(linux, Dict("cxxstring_abi" => "cxx03"))
    @test matching_entry([cxx11, musl], wanted("x86_64-linux-gnu")) === cxx11
    @test matching_entry([linux, musl], wanted("x86_64-linux-gnu-cxx11")) === linux
    @test matching_entry([cxx11, cxx03], wanted("x86_64-linux-gnu")) === nothing
    @test matching_entry([linux], Dict{String,String}()) === nothing
    @test matching_entry([Dict("git-tree-sha1" => "5")], Dict{String,String}()) !== nothing
end

@testset "compare" begin
    full = contents("lib:foo", "lib:foo_png", "lib:foo -> png")
    all_platforms = ["a", "b", "c", "d"]

    # Lost on one platform: a file, and a link of a file that is still there
    nofile, nolink = contents("lib:foo", "lib:foo -> png"), contents("lib:foo", "lib:foo_png")
    for (new, item) in ((nofile, "lib:foo_png"), (nolink, "lib:foo -> png"))
        r = compare([summary_of(p, full, p == "d" ? new : full) for p in all_platforms])
        @test r.partial == Dict(item => ["d"])
        @test isempty(r.total) && isempty(r.gaps) && isempty(r.known_gaps)
    end

    # One platform that still has it is enough; this is what libsixel v1.80.702 did
    r = compare([summary_of(p, full, p == "d" ? full : nolink) for p in all_platforms])
    @test r.partial == Dict("lib:foo -> png" => ["a", "b", "c"])

    # Lost everywhere
    r = compare([summary_of(p, full, nolink) for p in all_platforms])
    @test isempty(r.partial) && r.total == Dict("lib:foo -> png" => all_platforms)

    # The links of a file that is gone, or that can't be read, aren't reported
    gone = contents("lib:foo_png")
    @test keys(compare([summary_of(p, full, p == "d" ? gone : full) for p in all_platforms]).partial) == Set(["lib:foo"])
    unreadable = Contents(Set(["lib:foo", "lib:foo_png"]), Set{String}(), Set(["lib:foo"]))
    @test isempty(compare([summary_of(p, full, p == "d" ? unreadable : full) for p in all_platforms]).partial)

    # A library that the binary still gets at through another one isn't lost, as in wget2 v2.3.0
    direct = contents("exe:bar", "lib:foo", "lib:baz", "exe:bar -> foo", "exe:bar -> png", "lib:foo -> baz", "lib:baz -> foo", "lib:baz -> png")
    indirect = contents("exe:bar", "lib:foo", "lib:baz", "exe:bar -> foo", "lib:foo -> baz", "lib:baz -> foo", "lib:baz -> png")
    neither = contents("exe:bar", "lib:foo", "lib:baz", "exe:bar -> foo", "lib:foo -> baz", "lib:baz -> foo")
    @test isempty(compare([summary_of(p, direct, p == "d" ? direct : indirect) for p in all_platforms]).partial)
    @test keys(compare([summary_of(p, direct, p == "d" ? direct : neither) for p in all_platforms]).partial) == Set(["exe:bar -> png", "lib:baz -> png"])

    # A version in the name is no loss
    old, new = contents("lib:foo16", "exe:bar", "exe:bar -> foo16"), contents("lib:foo17", "exe:bar", "exe:bar -> foo17")
    @test all(isempty, compare([summary_of(p, old, new) for p in all_platforms]))

    # Gaps: of a new JLL, a new binary, a new platform, and one the previous release had already
    few = contents("lib:foo", "lib:foo -> png")
    r = compare([summary_of(p, nothing, p == "d" ? few : full) for p in all_platforms])
    @test r.gaps == Dict("lib:foo_png" => ["d"]) && isempty(r.known_gaps)
    r = compare([summary_of(p, few, p == "d" ? few : full) for p in all_platforms])
    @test r.gaps == Dict("lib:foo_png" => ["d"]) && isempty(r.known_gaps)
    r = compare([summary_of(p, p == "d" ? nothing : full, p == "d" ? few : full) for p in all_platforms])
    @test r.gaps == Dict("lib:foo_png" => ["d"]) && isempty(r.known_gaps)
    r = compare([summary_of(p, p == "d" ? few : full, p == "d" ? few : full) for p in all_platforms])
    @test isempty(r.gaps) && r.known_gaps == Dict("lib:foo_png" => ["d"])
end

@testset "report" begin
    full, less = contents("lib:foo", "lib:foo -> png"), contents("lib:foo")
    style(summaries; kwargs...) = (r = report("F/Foo", summaries; kwargs...); (r.style, r.failed, r.message === nothing))
    @test style([summary_of("a", full, full), summary_of("b", full, full)]) == ("success", false, true)
    partial = [summary_of("a", full, full), summary_of("b", full, less)]
    @test style(partial) == ("error", true, false)
    @test style(partial; allow_drop = true) == ("warning", false, false)
    @test style([summary_of("a", full, less), summary_of("b", full, less)]) == ("warning", false, false)
    # A failure to compare is told, but is no error
    @test style([summary_of("a", full, full), summary_of("b", nothing, less; problem = "HTTP 500")]) == ("warning", false, false)
end

@testset "summaries of tarballs" begin
    mktempdir() do dir
        # Not a JLL: there is no previous release
        bin, lib = mkpath(joinpath(dir, "prefix", "bin")), mkpath(joinpath(dir, "prefix", "lib"))
        cp(first(filter(contains("libjulia.so"), readdir(dirname(Base.julia_cmd()[1]) * "/../lib"; join=true))), joinpath(lib, "libfoo.so.1"); follow_symlinks = true)
        symlink("libfoo.so.1", joinpath(lib, "libother.so"))
        write(joinpath(lib, "libtrunc.so"), b"\x7fELF", zeros(UInt8, 3))
        write(joinpath(lib, "libscript.so"), "INPUT(-lfoo)")
        write(joinpath(lib, "libimport.dll"), "!<arch>\n")  # as in libpng v1.6.58
        write(joinpath(bin, "foo-config"), "#!/bin/sh")
        # The header of a static x86_64 ELF executable without any sections
        write(joinpath(bin, "static"), b"\x7fELF\x02\x01\x01", zeros(UInt8, 9), htol.(UInt16[2, 62]), htol(UInt32(1)),
              zeros(UInt8, 28), htol.(UInt16[64, 56, 0, 64, 0, 0]))
        write(joinpath(bin, "libfoo.dll.a"), "")
        products = mkpath(joinpath(dir, "products"))
        run(`tar -czf $(products)/NoSuchPackage.v1.2.3.x86_64-linux-gnu.tar.gz -C $(joinpath(dir, "prefix")) .`)
        cp(joinpath(products, "NoSuchPackage.v1.2.3.x86_64-linux-gnu.tar.gz"), joinpath(products, "NoSuchPackage-logs.v1.2.3.x86_64-linux-gnu.tar.gz"))
        main(products)
        @test filter(endswith(".toml"), readdir(products)) == ["NoSuchPackage.v1.2.3.x86_64-linux-gnu.contents.toml"]
        s = read_summary(joinpath(products, "NoSuchPackage.v1.2.3.x86_64-linux-gnu.contents.toml"))
        @test (s.jll, s.name, s.version, s.platform, s.previous, s.problem) == ("NoSuchPackage", "NoSuchPackage", "1.2.3", "x86_64-linux-gnu", "", "")
        @test s.old === nothing
        @test s.new.binaries == Set(["lib:foo", "lib:trunc", "exe:foo-config", "exe:static"])
        @test s.new.unparsed == Set(["lib:trunc"])
        @test all(startswith("lib:foo -> "), s.new.links)
    end
end

# Graphviz v15.1.0 -> v16.1.3, https://github.com/JuliaPackaging/Yggdrasil/pull/16157: x86_64
# FreeBSD lost the Pango plugin, and got it back by a change to the recipe
@testset "Graphviz" begin
    check(args...) = (out = IOBuffer(); p = run(pipeline(ignorestatus(addenv(`$(Base.julia_cmd()) --startup-file=no $(CHECK) G/Graphviz $args`, "BUILDKITE" => nothing)); stdout = out)); (p.exitcode, String(take!(out))))
    code, output = check(joinpath(FIXTURES, "bump"))
    @test code == 1
    @test contains(output, "- library `gvplugin_pango` on `x86_64-unknown-freebsd`\n")
    code, output = check(joinpath(FIXTURES, "bump"), "--allow-drop")
    @test code == 0
    code, output = check(joinpath(FIXTURES, "fixed"))
    @test code == 0
    @test !contains(output, "Report")
    mktempdir() do dir
        code, output = check(dir)
        @test code == 0
        @test contains(output, "no build summarized")
    end
end
