#!/bin/bash
# Tests `bin/propose.sh` against throwaway repositories, without opening pull requests.
set -euo pipefail

PROPOSE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../bin" && pwd)/propose.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
export OPEN_PR=false VERSION=1.5.7 RECIPE_REQUEST=Zstd
unset GITHUB_OUTPUT GITHUB_STEP_SUMMARY BRANCH COMMIT_TRAILER CONTEXT GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

git init --quiet --bare "${WORK}/origin.git"
git init --quiet -b master "${WORK}/repo"
cd "${WORK}/repo"
git remote add origin "${WORK}/origin.git"
mkdir -p Z/Zstd L/LibGit
printf 'version = v"1.5.6"\nhash = "aaa"\n' > Z/Zstd/build_tarballs.jl
printf 'version = v"1.0.0"\n' > L/LibGit/build_tarballs.jl
git add -A && git -c user.name=t -c user.email=t@example.com commit --quiet -m recipes && git push --quiet origin master
BASE="$(git rev-parse HEAD)"

# update <name> <command that edits the checkout> [<jq edit of the result>]: a result and
# patch as `prepare.jl` writes them
update() {
    local dir="${WORK}/$1"
    mkdir -p "${dir}"
    jq -nc '{"status":"proposed","name":"Zstd","recipe":"Z/Zstd","old_version":"1.5.6","new_version":"1.5.7"}' |
        jq -c "${3:-.}" > "${dir}/result.json"
    eval "$2"
    git add -A && git diff --cached > "${dir}/update.patch"
    git reset --quiet --hard "${BASE}" && git clean --quiet -fd
    echo "${dir}"
}
fails() {
    local what="$1"; shift
    if "$@" > "${WORK}/out" 2>&1; then echo "FAIL: ${what} was accepted"; cat "${WORK}/out"; exit 1; fi
    [[ -z "$(git status --porcelain)" ]] || git reset --quiet --hard "${BASE}"
    git checkout --quiet --detach "${BASE}"
    echo "ok: refuses ${what} ($(grep -o '::error::.*' "${WORK}/out" | head -1))"
}
pushed() { git ls-remote --heads origin "refs/heads/$1" | cut -f1; }

GOOD="$(update good "sed -i 's/1.5.6/1.5.7/; s/aaa/bbb/' Z/Zstd/build_tarballs.jl")"
GOOD8="$(update good8 "sed -i 's/1.5.6/1.5.8/; s/aaa/ccc/' Z/Zstd/build_tarballs.jl" '.new_version="1.5.8"')"

# The recipe's own branch, which a newer update overwrites
"${PROPOSE}" "${GOOD}" > /dev/null
first="$(pushed urdarbrunnr/zstd)"
[[ -n "${first}" && "$(git log -1 --format='%s|%an|%P' "${first}")" == "[Zstd] Update to v1.5.7|github-actions[bot]|${BASE}" ]]
[[ "$(git show --format= --name-only "${first}")" == "Z/Zstd/build_tarballs.jl" ]]
git show "${first}:Z/Zstd/build_tarballs.jl" | grep -q 'v"1.5.7"'
git checkout --quiet --detach "${BASE}"
for request in Z/Zstd /Z/Zstd/ zstd_jll " ZSTD "; do
    RECIPE_REQUEST="${request}" "${PROPOSE}" "${GOOD}" > /dev/null
    git checkout --quiet --detach "${BASE}"
done
echo "ok: takes the recipe by name or directory"
VERSION=v1.5.8 "${PROPOSE}" "${GOOD8}" > /dev/null
[[ "$(pushed urdarbrunnr/zstd)" != "${first}" && "$(git log -1 --format=%s "$(pushed urdarbrunnr/zstd)")" == "[Zstd] Update to v1.5.8" ]]
git show "$(pushed urdarbrunnr/zstd):Z/Zstd/build_tarballs.jl" | grep -q 'v"1.5.8"'
git checkout --quiet --detach "${BASE}"
echo "ok: pushes the recipe's own branch, and overwrites it"
fails "an older update over a newer one" "${PROPOSE}" "${GOOD}"

# A branch that the caller reserved, with a trailer
BRANCH=factory/issue-1 COMMIT_TRAILER="Factory-Operation: issue-1/abc" "${PROPOSE}" "${GOOD}" > /dev/null
git log -1 --format=%B "$(pushed factory/issue-1)" | grep -qx "Factory-Operation: issue-1/abc"
git checkout --quiet --detach "${BASE}"
echo "ok: pushes a reserved branch with a trailer"
BRANCH=factory/four VERSION=1.5.7.1 "${PROPOSE}" "${GOOD}" > /dev/null
git checkout --quiet --detach "${BASE}"
echo "ok: takes a version with more to it than major.minor.patch"
fails "an existing reserved branch" env BRANCH=factory/issue-1 "${PROPOSE}" "${GOOD}"
for branch in master main gha/update-manifest ../x a//b "a b" x/; do
    fails "the branch '${branch}'" env BRANCH="${branch}" "${PROPOSE}" "${GOOD}"
done
fails "a multi-line trailer" env BRANCH=factory/t COMMIT_TRAILER=$'A: b\nC: d' "${PROPOSE}" "${GOOD}"
fails "a version with shell syntax" env VERSION='1.0; echo x' "${PROPOSE}" "${GOOD}"
for version in 1.5.8 1.5 1.5.70 2.5.7 1.5.6; do
    fails "an update to another version than ${version}" env BRANCH=factory/v VERSION="${version}" "${PROPOSE}" "${GOOD}"
done
fails "a multi-line context" env BRANCH=factory/c CONTEXT=$'a\nb' "${PROPOSE}" "${GOOD}"
[[ -z "$(pushed factory/c)" ]]
for request in LibGit Zst Z/Zstd/x L/LibGit Zstd@1.5 ""; do
    fails "an update to another recipe than '${request}'" env BRANCH=factory/r RECIPE_REQUEST="${request}" "${PROPOSE}" "${GOOD}"
done
LIBGIT="$(update libgit "echo x >> L/LibGit/build_tarballs.jl" '.name="LibGit" | .recipe="L/LibGit" | .old_version="1.0.0"')"
fails "a patch to another recipe than the one asked for" env BRANCH=factory/r "${PROPOSE}" "${LIBGIT}"

# Patches that reach beyond the recipe's build_tarballs.jl
fails "a patch to another recipe" "${PROPOSE}" "$(update other "echo x >> L/LibGit/build_tarballs.jl")"
fails "a patch to two files" "${PROPOSE}" "$(update two "echo x >> Z/Zstd/build_tarballs.jl; echo x >> L/LibGit/build_tarballs.jl")"
fails "a new file" "${PROPOSE}" "$(update new "mkdir -p .github/workflows; echo x > .github/workflows/x.yml")"
fails "a mode change" "${PROPOSE}" "$(update mode "chmod +x Z/Zstd/build_tarballs.jl; echo x >> Z/Zstd/build_tarballs.jl")"
fails "a deletion" "${PROPOSE}" "$(update delete "rm Z/Zstd/build_tarballs.jl")"
fails "a rename" "${PROPOSE}" "$(update rename "git mv Z/Zstd/build_tarballs.jl Z/Zstd/other.jl")"

# Results that are not what `prepare.jl` writes
for edit in '.status="declined"' '.recipe="../Z/Zstd"' '.recipe="L/LibGit"' '.recipe=".github/workflows"' \
            '.name="a b"' '.name="$(id)"' '.old_version="1; id"' 'del(.name)' '.recipe=["Z/Zstd"]'; do
    dir="${WORK}/bad"; rm -rf "${dir}"; cp -r "${GOOD}" "${dir}"
    jq -c "${edit}" "${GOOD}/result.json" > "${dir}/result.json"
    fails "the result ${edit}" "${PROPOSE}" "${dir}"
done
fails "a missing patch" "${PROPOSE}" "${WORK}/nonexistent"

# Someone else's commit on the recipe's own branch
git checkout --quiet --detach "$(pushed urdarbrunnr/zstd)"
git -c user.name=t -c user.email=t@example.com commit --quiet --allow-empty -m "Fix the build"
git push --quiet origin HEAD:refs/heads/urdarbrunnr/zstd
fixed="$(pushed urdarbrunnr/zstd)"
git checkout --quiet --detach "${BASE}"
fails "replacing someone else's commit" env VERSION=1.5.8 "${PROPOSE}" "${GOOD8}"
[[ "$(pushed urdarbrunnr/zstd)" == "${fixed}" ]]

[[ "$(git ls-remote --heads origin | wc -l)" == 4 ]]
echo "All propose.sh tests passed"
