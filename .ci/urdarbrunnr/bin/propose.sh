#!/bin/bash
# Commits the update that `prepare.jl` worked out, pushes it to a branch of this repository
# and, unless told not to, opens a pull request for it (or moves the one already open from
# that branch to the new version).
#
#   propose.sh <directory with result.json and update.patch>
#
# The directory was produced by evaluating a recipe, so nothing in it is trusted: the patch
# may only change the one `build_tarballs.jl` that the result names, and no text from it
# reaches a shell or a commit unchecked.  Run this in a clean checkout of the commit that
# `prepare.jl` ran on, with credentials that may push here.
#
# Environment:
#   VERSION         the requested version, as upstream writes it (required)
#   BRANCH          the branch to push to; it must not exist yet.  By default the recipe's
#                   own `urdarbrunnr/<recipe>` branch, which is overwritten.
#   OPEN_PR         `false` to only push the branch (default: `true`)
#   CONTEXT         a reference to note in the pull request's body, e.g. an issue's URL
#   COMMIT_TRAILER  a `Key: value` trailer to add to the commit message
#   REMOTE          the remote to push to (default: `origin`)
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }
summary() { echo "$*"; [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || echo "$*" >> "${GITHUB_STEP_SUMMARY}"; }

UPDATE_DIR="${1:?usage: propose.sh <directory with result.json and update.patch>}"
RESULT="${UPDATE_DIR}/result.json"
PATCH="${UPDATE_DIR}/update.patch"
REMOTE="${REMOTE:-origin}"
[[ -f "${RESULT}" && ! -L "${RESULT}" && -f "${PATCH}" && ! -L "${PATCH}" ]] || die "No update to propose in ${UPDATE_DIR}"

field() { jq -er --arg key "$1" '.[$key] | strings' "${RESULT}"; }
[[ "$(field status)" == "proposed" ]] || die "The update was not proposed"
NAME="$(field name)"
RECIPE="$(field recipe)"
OLD_VERSION="$(field old_version)"

[[ "${NAME}" =~ ^[A-Za-z0-9][A-Za-z0-9_.+-]*$ ]] || die "Unexpected recipe name"
[[ "${RECIPE}" =~ ^[A-Za-z0-9][A-Za-z0-9@+._-]*(/[A-Za-z0-9][A-Za-z0-9@+._-]*){1,2}$ ]] || die "Unexpected recipe directory"
[[ "${OLD_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Unexpected current version"
VERSION="${VERSION#[vV]}"
[[ "${VERSION}" =~ ^[0-9][0-9A-Za-z.+_-]{0,63}$ ]] || die "Unexpected requested version"
FILE="${RECIPE}/build_tarballs.jl"
[[ -f "${FILE}" && ! -L "${FILE}" ]] || die "${FILE} is not a recipe of this checkout"
[[ -z "$(git status --porcelain)" ]] || die "The checkout is not clean"

# The patch may change the text of that one file, and nothing else about anything
if grep -Eq '^(new file mode|deleted file mode|old mode|new mode|rename |copy |similarity index|dissimilarity index|GIT binary patch|Binary files)' "${PATCH}"; then
    die "The patch does more than change a file's text"
fi
[[ "$(git apply --numstat "${PATCH}" | cut -f3-)" == "${FILE}" ]] || die "The patch does not change exactly ${FILE}"
git apply --index "${PATCH}"
[[ "$(git diff --cached --name-only)" == "${FILE}" ]] || die "The patch changed more than ${FILE}"

TITLE="[${NAME}] Update to v${VERSION}"
MESSAGE=("--message" "${TITLE}")
if [[ -n "${COMMIT_TRAILER:-}" ]]; then
    [[ "${COMMIT_TRAILER}" =~ ^[A-Za-z][A-Za-z0-9-]*:\ [A-Za-z0-9][A-Za-z0-9/_.-]{0,127}$ ]] || die "Unexpected commit trailer"
    MESSAGE+=("--message" "${COMMIT_TRAILER}")
fi

if [[ -n "${BRANCH:-}" ]]; then
    # A branch that the caller reserved: it is theirs alone, so it must be new
    [[ "${BRANCH}" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]{0,199}$ && "${BRANCH}" != *..* && "${BRANCH}" != *//* && "${BRANCH}" != */ ]] ||
        die "Unexpected branch name"
    [[ "${BRANCH}" != "master" && "${BRANCH}" != "main" && "${BRANCH}" != gha/* ]] || die "Not a branch to propose updates from"
    [[ -z "$(git ls-remote --heads "${REMOTE}" "refs/heads/${BRANCH}")" ]] || die "The branch ${BRANCH} already exists"
    PUSH=()
else
    # The recipe's own branch: a newer update replaces an older one
    BRANCH="urdarbrunnr/$(basename "${RECIPE}" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g')"
    PUSH=("--force")
fi

REPO="${GITHUB_REPOSITORY:-}"
EXISTING=""
if [[ "${OPEN_PR:-true}" != "false" ]]; then
    [[ -n "${REPO}" ]] || die "GITHUB_REPOSITORY is not set"
    EXISTING="$(gh api -X GET "repos/${REPO}/pulls" -f "head=${REPO%%/*}:${BRANCH}" -f state=open --jq '.[0] | select(. != null) | "\(.number)\t\(.title)"')"
    if [[ "${EXISTING#*$'\t'}" == "${TITLE}" ]]; then
        git reset --quiet --hard
        summary "Already proposed: https://github.com/${REPO}/pull/${EXISTING%%$'\t'*}"
        exit 0
    fi
fi

git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit --quiet "${MESSAGE[@]}"
COMMIT="$(git rev-parse HEAD)"
git push --quiet "${PUSH[@]}" "${REMOTE}" "${COMMIT}:refs/heads/${BRANCH}"
summary "Pushed ${COMMIT} to \`${BRANCH}\`: ${NAME} from v${OLD_VERSION} to v${VERSION}"
[[ -z "${GITHUB_OUTPUT:-}" ]] || printf 'commit=%s\nbranch=%s\n' "${COMMIT}" "${BRANCH}" >> "${GITHUB_OUTPUT}"

[[ "${OPEN_PR:-true}" != "false" ]] || exit 0

BODY="Update ${NAME} from v${OLD_VERSION} to v${VERSION}.

This pull request was generated automatically by [Urdarbrunnr](https://github.com/${REPO}/tree/master/.ci/urdarbrunnr): only the version and the hashes of the sources that follow from it were changed."
if [[ -n "${GITHUB_RUN_ID:-}" ]]; then
    BODY+="

Created by [this workflow run](${GITHUB_SERVER_URL:-https://github.com}/${REPO}/actions/runs/${GITHUB_RUN_ID})${GITHUB_ACTOR:+, triggered by @${GITHUB_ACTOR}}."
fi
if [[ -n "${CONTEXT:-}" ]]; then
    [[ "${#CONTEXT}" -le 300 && "${CONTEXT}" != *$'\n'* ]] || die "Unexpected context"
    BODY+="

Ref ${CONTEXT}"
fi

if [[ -z "${EXISTING}" ]]; then
    URL="$(gh pr create --repo "${REPO}" --head "${BRANCH}" --title "${TITLE}" --body "${BODY}")"
    summary "Opened ${URL}"
else
    NUMBER="${EXISTING%%$'\t'*}"
    gh api -X PATCH "repos/${REPO}/pulls/${NUMBER}" -f "title=${TITLE}" -f "body=${BODY}" --silent
    summary "Updated https://github.com/${REPO}/pull/${NUMBER} (was: ${EXISTING#*$'\t'})"
fi
