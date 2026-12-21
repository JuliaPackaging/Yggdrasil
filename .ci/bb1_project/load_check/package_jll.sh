#!/bin/bash
# Packages the JLL of a BinaryBuilder (v1) project from the tarballs of its builds for the
# platforms with the given triplets (e.g. `x86_64-linux-gnu-cxx03 x86_64-linux-gnu-cxx11`),
# without deploying it anywhere, into a depot, `jll-depot.tar.gz` (see `package_jll.jl`),
# for `.ci/load_check/load_check.jl`.  On Buildkite, those tarballs are first downloaded
# from the build steps; otherwise they must be in `<project>/products`.
#
#   package_jll.sh <project> <triplet>...
set -euo pipefail

SCRIPT_DIR="$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
YGGDRASIL_BASE="$( cd -- "${SCRIPT_DIR}/../../.." &> /dev/null && pwd )"
export JULIA_PROJECT="${YGGDRASIL_BASE}/.ci/bb1_project"
export JULIA_PKG_GC_AUTO=0
# Exported for BinaryBuilder, which reads it on Yggdrasil's CI (`YGGDRASIL=true`) to link the
# recipe in the README of the JLL, as it does when registering
export PROJECT="${1%/}"
shift
TRIPLETS=("$@")

echo "--- Setup Julia packages"
julia --color=yes -e 'import Pkg; Pkg.instantiate(); Pkg.precompile()'

cd "${YGGDRASIL_BASE}"
# Leave nothing of an earlier run behind if this one fails
rm -rf jll-depot.tar.gz
if [[ -n "${BUILDKITE:-}" ]]; then
    echo "--- Downloading the build products"
    rm -rf "${PROJECT}/products"
    # The tarball of each build, and its metadata.  A tarball may name its platform with an
    # OS version, and one that is missing is reported below.
    for TRIPLET in "${TRIPLETS[@]}"; do
        buildkite-agent artifact download "${PROJECT}/products/*.${TRIPLET}*" "${YGGDRASIL_BASE}" || true
    done
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

echo "--- Generating meta.json"
(cd "${PROJECT}" && julia --compile=min ./build_tarballs.jl --meta-json="${WORK_DIR}/meta.json")

echo "--- Packaging the JLL of ${PROJECT}"
# BinaryBuilder bounds concurrent tarball inspection to avoid exhausting TMPDIR.
julia --color=yes --threads "${BINARYBUILDER_NPROC:-8}" "${SCRIPT_DIR}/package_jll.jl" "${WORK_DIR}/meta.json" "${PROJECT}/products" "${WORK_DIR}" "${TRIPLETS[@]}"
tar -czf jll-depot.tar.gz -C "${WORK_DIR}" jll-depot
echo "Wrote ${YGGDRASIL_BASE}/jll-depot.tar.gz, for:"
cat "${WORK_DIR}/jll-depot/jlls.txt"
