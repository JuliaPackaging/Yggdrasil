#!/bin/bash
# Registers the BinaryBuilder2 packages that the given projects build, in that order, into
# a throwaway local universe without deploying them anywhere, and packs their JLLs, with a
# registry for them, into a depot, `jll-depot.tar.gz`, and the artifacts that a load-check
# agent may install into `jll-artifacts/<hash>.tar.gz` (see `export_depot.jl`), for
# `.ci/load_check/load_check.jl`.  On Buildkite, the build products are first downloaded from the build
# steps.  `--build-hashes` and `--package-hashes` select the packages to register and the
# builds to register them with (see `register_package.jl`).
#
#   package_jlls.sh [--build-hashes=<list>] [--package-hashes=<list>] <project>...
set -euo pipefail

SCRIPT_DIR="$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
YGGDRASIL_BASE="$( cd -- "${SCRIPT_DIR}/../../.." &> /dev/null && pwd )"
export JULIA_PROJECT="${YGGDRASIL_BASE}/.ci/bb2_project"
export JULIA_PKG_GC_AUTO=0
# BinaryBuilder2 commits the JLLs and the universe's registry
export GIT_AUTHOR_NAME="jlbuild" GIT_COMMITTER_NAME="jlbuild"
export GIT_AUTHOR_EMAIL="juliabuildbot@gmail.com" GIT_COMMITTER_EMAIL="juliabuildbot@gmail.com"

echo "--- Setup Julia packages"
julia --color=yes -e 'import Pkg; Pkg.instantiate(); Pkg.precompile()'

cd "${YGGDRASIL_BASE}"
if [[ -n "${BUILDKITE:-}" ]]; then
    echo "--- Downloading the build products"
    for PROJ in "$@"; do
        [[ "${PROJ}" == --* ]] && continue
        buildkite-agent artifact download "${PROJ}/products/*" "${YGGDRASIL_BASE}"
    done
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT
echo "--- Registering $*"
rm -rf jll-artifacts
BB2_EXPORT_DIR="${WORK_DIR}" julia --color=yes "${JULIA_PROJECT}/register_package.jl" "$@"
tar -czf jll-depot.tar.gz -C "${WORK_DIR}" jll-depot
mkdir -p "${WORK_DIR}/jll-artifacts"
mv "${WORK_DIR}/jll-artifacts" jll-artifacts
echo "Wrote ${YGGDRASIL_BASE}/jll-depot.tar.gz, for:"
cat "${WORK_DIR}/jll-depot/jlls.txt"
echo "Wrote ${YGGDRASIL_BASE}/jll-artifacts/:"
du -sh jll-artifacts
# Buildkite rejects the upload of an artifact larger than this
MAX_ARTIFACT_SIZE=$((10 * 1024 * 1024 * 1024))
TOO_LARGE="$(find jll-depot.tar.gz jll-artifacts -type f -size +"${MAX_ARTIFACT_SIZE}"c)"
if [[ -n "${TOO_LARGE}" ]]; then
    echo "Over Buildkite's artifact size limit of ${MAX_ARTIFACT_SIZE} bytes:" >&2
    ls -l ${TOO_LARGE} >&2
    exit 1
fi
