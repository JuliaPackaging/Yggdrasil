---
name: testing-jll
description: How to test every Yggdrasil recipe before merging. Use before merging any new or changed recipe, and when running build_tarballs.jl with --deploy=local, --skip-build or --debug, loading a locally built JLL, or testing tarballs from CI artifacts.
---

# Testing a JLL

Build the recipe for each of Linux, macOS and Windows that it supports, and test the JLL on your own machine with the binaries built for its native platform, e.g. `aarch64-apple-darwin` on Apple silicon, not `x86_64-apple-darwin` under Rosetta.

Build one platform of each of these OSes, your machine's among them, and deploy a local JLL (on macOS this needs Docker; see [Prerequisites](../../../AGENTS.md#prerequisites)):

```bash
cd X/PackageName
julia --project build_tarballs.jl --verbose --deploy=local x86_64-linux-gnu,aarch64-apple-darwin,x86_64-w64-mingw32
```

This puts tarballs in `products/` and writes a local JLL package to `~/.julia/dev/PackageName_jll/`. The trailing comma-separated triplets replace the recipe's platforms; omit them to build all of them. Give each with the tags the recipe's platforms carry, as in the tarball names, e.g. `x86_64-linux-gnu-cxx11` or `aarch64-apple-darwin-libgfortran5`. Building for macOS needs Apple's SDK license accepted once: set `BINARYBUILDER_AUTOMATIC_APPLE=true`, or the build stops with an error. Use it for local testing only, never narrow `platforms` in the recipe to match. While iterating on a failing build, add `--debug` to drop into the sandbox shell on failure.

This is for your own recipes; someone else's PR is tested only as [Security](../../../AGENTS.md#security) allows.

To test without building locally, open a draft PR and wait for the Buildkite jobs. Download your host platform's tarball from its job's Artifacts tab into an empty `products/` directory in the recipe, then write the local JLL from it without building, here on arm64 macOS:

```bash
julia --project build_tarballs.jl --skip-build --deploy=local aarch64-apple-darwin
```

Load the JLL in a fresh environment. Each `ExecutableProduct` symbol becomes a function returning a `Cmd`:

```julia
using Pkg
Pkg.activate(; temp=true)
Pkg.develop(path=expanduser("~/.julia/dev/PackageName_jll"))
using PackageName_jll
@assert PackageName_jll.is_available()  # false when no artifact matches this machine
run(`$(PackageName_jll.executable_name()) --version`)
```

Repeat this with the lowest Julia version that `julia_compat` admits, the `julia` entry under `[compat]` in the JLL's `Project.toml`, e.g. `julia +1.6` with juliaup. General's AutoMerge imports the JLL on that version and blocks registration if the import fails. A common cause is a dependency bound whose releases all require a newer Julia or a newer stdlib JLL than that version ships. Then raise `julia_compat` to the oldest Julia on which the JLL loads. juliaup's Julia 1.6 on arm64 macOS is an x86_64 build, so add `x86_64-apple-darwin` to the triplets you deploy for it.

Check that:

- [ ] It builds for each of Linux, macOS and Windows that it supports
- [ ] The JLL imports without warnings or errors on your machine, with its native platform's binaries; this dlopens its libraries and their dependencies
- [ ] It also imports on the lowest Julia version that `julia_compat` admits
- [ ] Executables run (at least `--version` or `--help`)
- [ ] Platform-specific behavior works, if any
- [ ] Packages that will use the JLL pass their tests with it (`Pkg.add` them to the same environment)
- [ ] After merging, the registration PR in General passes AutoMerge, or is merged by hand when its failure is spurious
