#!/bin/bash
# Fail on error
set -e

SCRIPT_DIR="$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
YGGDRASIL_BASE="$(dirname "${SCRIPT_DIR}")"
export JULIA_PROJECT="${JULIA_PROJECT:-${YGGDRASIL_BASE}/${JULIA_PROJECT_RELATIVE:-/foo}}"

# Early-exit if someone is blindly running this manually
if [[ ! -d "${JULIA_PROJECT:-}" ]]; then
    echo "ERROR: Must set JULIA_PROJECT to one of:" >&2
    echo "  - ${YGGDRASIL_BASE}/.ci/bb1_project" >&2
    echo "  - ${YGGDRASIL_BASE}/.ci/bb2_project" >&2
    echo "Current value: '${JULIA_PROJECT:-}'" >&2
    exit 1
fi

# Clear secrets from environment

# Add our shared depot cache to the end of JULIA_DEPOT_PATH which is already
# filled out by `julia-buildkite-plugin` to our agent/pipeline-specific depot path.
# Make sure to append a colon at the end to allow use of shipped stdlib caches.
export JULIA_DEPOT_PATH="${JULIA_DEPOT_PATH}:/sharedcache/depot:"
echo "--- Set JULIA_DEPOT_PATH to ${JULIA_DEPOT_PATH}"

echo "--- Setup Julia packages"
julia --color=yes -e 'import Pkg; Pkg.instantiate(); Pkg.precompile()'

# Parallel auditor can end up opening loads of files and causing
# "Too many open files" errors.  Increase the limit.
ulimit -n 65536

# Cleanup temporary things that might have been left-over
echo "--- Cleanup"
"${YGGDRASIL_BASE}/clean_builds.sh"
"${YGGDRASIL_BASE}/clean_products.sh"

echo "+++ Build"
# Start Julia with multiple threads to make auditor parallel.
julia --threads "${BINARYBUILDER_NPROC:-16}" ./build_tarballs.jl --verbose "$@"

# GitHub rejects release assets of 2 GiB or more, which would only fail registration after merge
too_large=$(find products -name '*.tar.*' -size +2147483647c -printf '  %p: %s bytes\n')
if [[ -n "${too_large}" ]]; then
    echo "+++ Tarballs too large for GitHub" >&2
    echo "ERROR: Too large for a GitHub release asset, which must be under 2 GiB (2147483648 bytes):" >&2
    echo "${too_large}" >&2
    echo "Try passing compression_format=\"xz\" to build_tarballs, if the recipe doesn't already." >&2
    exit 1
fi

# For the comparison with the previous release, see `.ci/contents_diff/`.  That is no reason
# to fail the build.
if [[ -n "${SUMMARIZE_CONTENTS:-}" ]]; then
    echo "--- Summarize contents"
    timeout 30m julia "${YGGDRASIL_BASE}/.ci/contents_diff/summarize.jl" products || echo "WARNING: Could not summarize the contents" >&2
fi
