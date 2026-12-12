#!/bin/bash
# Prints the commit to update a recipe at: the given one, or master's tip.  It must be on
# master, so that the recipe that `prepare.jl` evaluates there has been reviewed.
#
#   base.sh [<commit>]
#
# Environment: GITHUB_REPOSITORY, and GH_TOKEN for `gh`.
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }

BASE="${1:-}"
[[ -z "${BASE}" || "${BASE}" =~ ^[0-9a-f]{7,40}$ ]] || die "The base must be a commit hash"
REPO="${GITHUB_REPOSITORY:?}"
SHA="$(gh api "repos/${REPO}/commits/${BASE:-master}" --jq .sha)"
[[ "${SHA}" =~ ^[0-9a-f]{40}$ ]] || die "Unexpected commit ${SHA}"
STATUS="$(gh api "repos/${REPO}/compare/${SHA}...master?per_page=1" --jq .status)"
[[ "${STATUS}" == "identical" || "${STATUS}" == "ahead" ]] || die "${SHA} is not a commit of master"
echo "${SHA}"
