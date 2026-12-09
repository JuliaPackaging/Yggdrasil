#!/bin/bash
# Installs and loads JLLs on the Julia in `PATH`, from the depot that
# `.ci/bb2_project/load_check/package_jlls.sh` or `.ci/bb1_project/load_check/package_jll.sh`
# packed, next to a fresh copy of `General`: the JLLs given, or else every JLL in the
# depot.  With `--oldest-julia-only`, only those whose `julia` compat allows no older Julia.
#
#   load_check.sh <jll-depot.tar.gz> [--oldest-julia-only] [<Name>_jll@<version>...]
#
# Into the depot, it unpacks the artifacts that this Julia's Pkg installs with the JLLs,
# from `jll-artifacts/<hash>.tar.gz` next to the depot's tarball.  With
# `LOAD_CHECK_PACKAGE_STEP` set, those that are not there yet are first downloaded from that
# Buildkite step.
set -euo pipefail

SCRIPT_DIR="$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
BUNDLE="$1"
shift
ARGS=()
CHECK_JLLS=()
for ARG in "$@"; do
    if [[ "${ARG}" == --* ]]; then
        ARGS+=("${ARG}")
    else
        CHECK_JLLS+=("${ARG}")
    fi
done

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT
tar -xzf "${BUNDLE}" -C "${WORK_DIR}"
DEPOT="${WORK_DIR}/jll-depot"

echo "--- Cloning General"
# A plain directory rather than a git repository, so that no Julia version tries to update it
git clone --quiet --depth=1 https://github.com/JuliaRegistries/General "${DEPOT}/registries/General"
rm -rf "${DEPOT}/registries/General/.git"

# Besides that depot, only Julia's bundled depot, with its precompiled standard libraries
BUNDLED_DEPOT="$(julia --startup-file=no -e 'print(abspath(Sys.BINDIR, Base.DATAROOTDIR, "julia"))')"
export JULIA_DEPOT_PATH="${DEPOT}:${BUNDLED_DEPOT}"
export JULIA_PKG_SERVER=""
export JULIA_PKG_GC_AUTO=0

echo "--- Unpacking the artifacts that this Julia installs"
BUNDLE_DIR="$(dirname "${BUNDLE}")"
julia --startup-file=no "${SCRIPT_DIR}/load_jlls.jl" --list-artifacts > "${WORK_DIR}/artifacts.txt"
mapfile -t HASHES < "${WORK_DIR}/artifacts.txt"
for HASH in "${HASHES[@]}"; do
    TARBALL="${BUNDLE_DIR}/jll-artifacts/${HASH}.tar.gz"
    if [[ ! -f "${TARBALL}" && -n "${LOAD_CHECK_PACKAGE_STEP:-}" ]]; then
        buildkite-agent artifact download "jll-artifacts/${HASH}.tar.gz" "${BUNDLE_DIR}" --step "${LOAD_CHECK_PACKAGE_STEP}" || true
    fi
    if [[ -f "${TARBALL}" ]]; then
        mkdir -p "${DEPOT}/artifacts/${HASH}"
        tar -xzf "${TARBALL}" -C "${DEPOT}/artifacts/${HASH}"
        echo "${HASH}"
    else
        # Then Pkg fails to install it, and the check of its JLL fails
        echo "${HASH}: no jll-artifacts/${HASH}.tar.gz" >&2
    fi
done

mapfile -t JLLS < "${DEPOT}/jlls.txt"
for JLL in "${CHECK_JLLS[@]}"; do
    if ! printf '%s\n' "${JLLS[@]}" | grep -xF "${JLL}" > /dev/null; then
        echo "${JLL} is not in the depot, which holds: ${JLLS[*]}" >&2
        exit 1
    fi
done
# Only the JLLs' own registry provides them: before v1.5, Pkg applies the version ranges in
# `General`'s `Compat.toml` and `Deps.toml` to the versions of other registries too.
for NAME in $(printf '%s\n' "${JLLS[@]%@*}" | sort -u); do
    grep -v -F "name = \"${NAME}\"," "${DEPOT}/registries/General/Registry.toml" > "${WORK_DIR}/Registry.toml"
    mv "${WORK_DIR}/Registry.toml" "${DEPOT}/registries/General/Registry.toml"
done

if [[ ${#CHECK_JLLS[@]} -eq 0 ]]; then
    CHECK_JLLS=("${JLLS[@]}")
fi
julia --startup-file=no --color=yes "${SCRIPT_DIR}/load_jlls.jl" "${ARGS[@]}" "${CHECK_JLLS[@]}"
