#!/bin/bash
# Packages the JLL of a BinaryBuilder (v1) project from the tarballs of the builds that the
# load-check agents of the given platforms can load (e.g. `x86_64-linux-gnu any`), without
# deploying it anywhere, into a depot, `jll-depot.tar.gz`, and its artifacts into
# `jll-artifacts/<hash>.tar.gz` (see `package_jll.jl`), for `.ci/load_check/load_check.jl`.
# On Buildkite, those tarballs are first downloaded from the build steps; otherwise they
# must be in `<project>/products`.
#
#   package_jll.sh <project> <load-check platform>...
set -euo pipefail

SCRIPT_DIR="$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
YGGDRASIL_BASE="$( cd -- "${SCRIPT_DIR}/../../.." &> /dev/null && pwd )"
export JULIA_PROJECT="${YGGDRASIL_BASE}/.ci/bb1_project"
export JULIA_PKG_GC_AUTO=0
PROJECT="${1%/}"
shift
CHECK_PLATFORMS=("$@")

echo "--- Setup Julia packages"
julia --color=yes -e 'import Pkg; Pkg.instantiate(); Pkg.precompile()'

cd "${YGGDRASIL_BASE}"
# Leave nothing of an earlier run behind if this one fails
rm -rf jll-depot.tar.gz jll-artifacts
if [[ -n "${BUILDKITE:-}" ]]; then
    echo "--- Downloading the build products"
    rm -rf "${PROJECT}/products"
    # Only the builds that those agents can load; a project has no `any` build if it has
    # others, so some of these match nothing
    for PLATFORM in "${CHECK_PLATFORMS[@]}"; do
        if [[ "${PLATFORM}" == "any" ]]; then PLATFORM="any."; fi
        buildkite-agent artifact download "${PROJECT}/products/*.${PLATFORM}*" "${YGGDRASIL_BASE}" || true
    done
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

echo "--- Generating meta.json"
(cd "${PROJECT}" && julia --compile=min ./build_tarballs.jl --meta-json="${WORK_DIR}/meta.json")

echo "--- Packaging the JLL of ${PROJECT}"
# BinaryBuilder bounds concurrent tarball inspection to avoid exhausting TMPDIR.
julia --color=yes --threads "${BINARYBUILDER_NPROC:-8}" "${SCRIPT_DIR}/package_jll.jl" "${WORK_DIR}/meta.json" "${PROJECT}/products" "${WORK_DIR}" "${CHECK_PLATFORMS[@]}"
tar -czf jll-depot.tar.gz -C "${WORK_DIR}" jll-depot
mv "${WORK_DIR}/jll-artifacts" jll-artifacts
echo "Wrote ${YGGDRASIL_BASE}/jll-depot.tar.gz, for:"
cat "${WORK_DIR}/jll-depot/jlls.txt"
echo "Wrote ${YGGDRASIL_BASE}/jll-artifacts/:"
du -sh jll-artifacts
