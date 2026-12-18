# Yggdrasil CI on Buildkite

Yggdrasil's CI is split across **two** Buildkite pipelines so that the secret
used to publish packages is never exposed to the (potentially untrusted)
`build_tarballs.jl` code that runs during a build.

```
                         ┌─────────────────────────────────────────────┐
   push / PR  ─────────► │  yggdrasil  (main pipeline)                  │
                         │                                              │
                         │  pipeline.yml                                │
                         │    └─ forerunner ─► generator.jl             │
                         │         dynamically uploads, per project:    │
                         │           • build_step   (one per platform)  │
                         │           • wait                             │
                         │           • trigger_registration_step ───────┼──┐
                         └──────────────────────────────────────────────┘  │
                                                                            │ trigger
                                                                            ▼
                         ┌──────────────────────────────────────────────┐
                         │  yggdrasil-register  (register pipeline)       │
                         │                                                │
                         │  register_pipeline.yml                         │
                         │    └─ register.sh ─► register_package.jl       │
                         │         publication secrets                    │
                         └────────────────────────────────────────────────┘
```

## Why two pipelines?

We moved off `cryptic-buildkite-plugin` to native [Buildkite
secrets](https://buildkite.com/docs/pipelines/security/secrets/buildkite-secrets).
Buildkite secrets are scoped per pipeline, so the tokens used to push `*_jll`
packages, create releases, and register packages
are readable **only** from the trusted `yggdrasil-register` pipeline.

The build steps run `build_tarballs.jl`, which is arbitrary code coming from
PRs. Those steps must never have access to publication tokens. By performing the
registration in a separate pipeline that is *triggered* (rather than running
the registration inline in the main pipeline), the tokens are only ever present
in the trusted registration job.


## `yggdrasil` — the main pipeline

* **WebUI step:** see [`0_webui.yml`](./0_webui.yml). It runs
  `buildkite-agent pipeline upload .buildkite/pipeline.yml`.
* [`pipeline.yml`](./pipeline.yml) uses the `JuliaCI/forerunner` plugin to
  detect which top-level project directories changed and runs
  [`generator.jl`](./generator.jl) for each of them.
* [`generator.jl`](./generator.jl) generates, per project, a group with a
  `build_step` per platform, a `wait`, and finally a
  `trigger_registration_step`. **The `trigger_registration_step` is only
  emitted for non-PR builds (i.e. on `master`); it is never added on PR
  builds.** PRs therefore build the tarballs to verify they compile, but never
  trigger the `yggdrasil-register` pipeline and never publish anything.
* **BinaryBuilder2 projects**, on PRs and `master` alike, are additionally
  load-checked: a step of the build's own pipeline, which has no secrets,
  registers all their packages into a throwaway local universe, deploying
  nothing, and passes the resulting JLLs, with a registry for them, as the
  depot `jll-depot.tar.gz` to the next steps, and each of their artifacts that
  these may install as `jll-artifacts/<hash>.tar.gz`.  These download only the
  artifacts that their Julia's Pkg selects, install each JLL from that depot
  and load it (see `.ci/bb2_project/load_check/` and `.ci/load_check/`) on
  the oldest Julia version that its `julia` compat allows (at least v1.3) and
  on the latest Julia release.  On `master`, the registration doesn't wait for
  these checks.  The checks run on x86_64 Linux (glibc) agents, so only JLLs
  with an artifact for that platform (or for `any`) are checked; a build with
  none, e.g. one for Windows only, gets no load-check steps at all.  The checks wait
  only for the builds of those artifacts and, of a JLL's cross-compilers for
  different targets, only for one: the one that targets x86_64 Linux (glibc)
  itself, if there is one.
* **BinaryBuilder (v1) projects** are load-checked the same way, on PRs only,
  on each platform in `BB1_LOAD_CHECK_PLATFORMS` (see [`utils.jl`](./utils.jl))
  that they build for, which is only x86_64 Linux (glibc) as this Buildkite
  cluster has no other agents: once a project's builds for such a platform are done, a
  step without secrets generates its JLL from their tarballs alone, as
  registration would after a merge, but deploys nothing (see
  `.ci/bb1_project/load_check/`).  The next steps, on agents of that platform,
  install that JLL and load it and its products (see `.ci/load_check/`), on
  the oldest and the newest Julia version that its `julia` compat allows, as
  General's AutoMerge installs it on those after the merge.  The oldest has no
  floor: a JLL that fails there should raise its `julia_compat`.  The newest
  is at most the Julia that runs BinaryBuilder here.  x86_64 Linux (glibc)
  also checks the `any` JLLs.  There is no check for a
  `[skip build]` commit, or for the projects in `REUSE_TARBALLS`.
* **Contents comparison:** on PRs, the tarballs of a project are compared with
  those of the JLL's previous release (see
  [`.ci/contents_diff/`](../.ci/contents_diff/)), since a build that can't find an
  optional dependency usually goes on without it and succeeds.  What is compared
  are the names of the libraries and executables, and of the libraries that each
  of them links, other than those of the OS and the compiler.  Each build job
  downloads the previous release for its platform and uploads a summary of both,
  `*.contents.toml`; that never fails the build.  BinaryBuilder2 names its
  archives by hashes, so `scheduler.jl` tells each build job which JLL, artifact,
  version and platform they are.  Then one step per project compares the
  summaries of all platforms, for each artifact of each JLL:

  | What | How it is reported |
  | --- | --- |
  | lost on some platforms, while others still have it | error: the step fails |
  | lost on every platform that had it | warning |
  | a comparison that failed | warning |
  | a library or executable that at most a quarter of the platforms lack, if it, the platform or the JLL is new | info |
  | the same, but the previous release lacked it already | only in the step's log |

  `[drop contents]` in the message of the PR's last commit turns the error into a
  warning.  The tests are
  `julia --project=.ci/bb1_project .ci/contents_diff/test/runtests.jl`; they also
  run with `.ci/bb2_project`.
* The `build_step` and `trigger_registration_step` helpers live in
  [`utils.jl`](./utils.jl).
* Builds upload tarballs and their metadata sidecars as Buildkite artifacts.

## `yggdrasil-register` — the register pipeline

* This pipeline is only ever reached on `master`. The main pipeline emits the
  `trigger_registration_step` only for non-PR builds, but PR code controls the
  steps of its own build, so that is not what enforces it. Buildkite settings do:
  - a `pipeline.trigger_build.pipeline` rule (yggdrasil → yggdrasil-register)
    only lets non-PR `master` webhook builds (and rebuilds of them) trigger this
    pipeline, for branch `master` and the triggering build's own commit;
  - the secrets' access policy requires this pipeline's id, `build_branch: master`
    and `build_source: trigger_job`;
  - `register.sh` refuses a `BUILD_ID` other than the triggering build.
* **WebUI step:** see
  [`0_webui_yggdrasil_register.yml`](./0_webui_yggdrasil_register.yml). It runs
  `buildkite-agent pipeline upload .buildkite/register_pipeline.yml`.
* [`register_pipeline.yml`](./register_pipeline.yml) runs
  [`register.sh`](./register.sh) inside a concurrency gate and declares both
  publication secrets.
* The triggering build supplies `NAME`, `PROJECT`, `SKIP_BUILD`, `BUILD_ID`
  (and the registry / pkg-server env) through the trigger step's `build.env`.
* `register.sh` regenerates the `meta.json` with both publication tokens cleared,
  starts Julia with multiple threads, and then runs
  [`.ci/bb1_project/register_package.jl`](../.ci/bb1_project/register_package.jl) with the tokens
  available.
* `register_package.jl` downloads the freshly-built tarballs and metadata from the
  triggering build with
  `buildkite-agent artifact download --build $BUILD_ID ...`, pushes the
  `*_jll` package, uploads the tarballs to GitHub releases, and registers the
  package to the General registry.

The register pipeline uses a global concurrency gate to keep at most three
registrations in flight. The registration step also has a per-package concurrency
group, so two builds cannot register the same JLL concurrently.

## Required Buildkite configuration

1. Create the `yggdrasil-register` pipeline (slug **`yggdrasil-register`** —
   the `trigger_registration_step` targets this exact slug).
2. Point its WebUI step at
   `buildkite-agent pipeline upload .buildkite/register_pipeline.yml`.
3. Add the `GITHUB_TOKEN` and `REGISTRY_GITHUB_TOKEN` Buildkite secrets and scope
   them so they are readable **only** by the `yggdrasil-register` pipeline.
