#!/bin/bash
set -euo pipefail

usage='Usage: GITHUB_REPOSITORY=<owner/repo> GITHUB_REF_NAME=<branch of the push> GITHUB_SHA=<commit on it> GITHUB_RUN_ID=<run id> merged-pass.sh <job>...
Run it from the root of the checkout, with the commit and its parent. When the merged pull request
checked the tree of the commit and each job passed there, it writes the run that passed to
.build/passed/<job>/run and reuse=true to GITHUB_OUTPUT. In any other case it prints why, writes
nothing and exits 0, so the push run on main runs each job in full.'
if [[ $# -lt 1 || ! "${GITHUB_REPOSITORY:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || -z "${GITHUB_REF_NAME:-}" || ! "${GITHUB_SHA:-}" =~ ^[0-9a-f]{40}$ || ! "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$usage" >&2
    exit 64
fi
repo="$GITHUB_REPOSITORY"
sha="$GITHUB_SHA"

none() {
    echo "This run reuses no result of a pull request, because $1."
    exit 0
}
api() {
    gh api "$1" --jq "$2"
}

pulls="$(api "repos/$repo/commits/$sha/pulls?per_page=100" \
    ".[] | select(.merge_commit_sha == \"$sha\" and .merged_at != null) | [.number, .head.sha, (.head.repo.full_name // \"a deleted repo\"), .base.ref, .head.ref] | @tsv")" ||
    none "the GitHub API did not list the pull requests of $sha"
[[ -n "$pulls" ]] || none "no merged pull request made $sha"
[[ "$pulls" != *$'\n'* ]] || none "more than one merged pull request made $sha"
IFS=$'\t' read -r number head head_repo base branch <<<"$pulls"
[[ "$head_repo" == "$repo" ]] || none "the head of #$number is in $head_repo, not in $repo"
[[ "$base" == "$GITHUB_REF_NAME" ]] || none "#$number was merged into $base, not into $GITHUB_REF_NAME"
# WARNING: GitHub keeps the runs of each pull request under the head commit only. Another pull request with the same head can have another base, and so a pass for another tree. The results below are those of the branch of the merged pull request, so that branch must have had no other pull request.
[[ "$branch" =~ ^[A-Za-z0-9._/-]+$ ]] || none "the branch name of #$number has a character that this script does not read"
others="$(api "repos/$repo/pulls?state=all&head=${repo%%/*}:$branch&per_page=100" '[.[] | select(.head.ref == "'"$branch"'")] | length')" ||
    none "the GitHub API did not list the pull requests of the branch $branch"
[[ "$others" == 1 ]] || none "the branch $branch of #$number had $others pull requests, so a result can be of another one"

tree="$(git rev-parse -q --verify "$sha^{tree}")" || none "the checkout does not have $sha"
head_tree="$(api "repos/$repo/git/commits/$head" .tree.sha)" || none "the GitHub API did not give the tree of $head"
[[ "$tree" == "$head_tree" ]] || none "$sha has the tree $tree, and the head $head of #$number has the tree $head_tree"

# WARNING: a pull request run checks the merge of its head into its base, not the head. Both have the same tree only when the head already has the base, so the head must have the commit before the merge, and the base must always have been main.
parent="$(git rev-parse -q --verify "$sha^")" || none "the checkout does not have the parent of $sha"
behind="$(api "repos/$repo/compare/$parent...$head?per_page=1" .behind_by)" || none "the GitHub API did not compare $parent with $head"
[[ "$behind" == 0 ]] || none "the head $head of #$number is $behind commits behind $parent, the commit before the merge"
# WARNING: GitHub names no base in the runs of a merged pull request, so a run on an earlier base looks the same as a run on main.
moves="$(gh api --paginate "repos/$repo/issues/$number/events?per_page=100" --jq '.[].event | select(. == "base_ref_changed" or . == "automatic_base_change_succeeded")')" ||
    none "the GitHub API did not list the events of #$number"
[[ -z "$moves" ]] || none "the base of #$number changed, so a result can be of a merge into another branch"

# WARNING: a pull request of a fork or of another branch can have the same head commit. Only a run of the branch of the merged pull request in this repo counts.
results="$(RESULTS_OF_REPOSITORY="$repo" RESULTS_OF_BRANCH="$branch" bash "$(dirname "$0")/job-results.sh" "$head" "$@")" || none "the GitHub API did not give the results of $head"
while IFS=$'\t' read -r job conclusion url; do
    [[ "$conclusion" != none ]] || none "no pull_request run of checks.yml finished $job on $head"
    [[ "$conclusion" == success ]] || none "$job ended with $conclusion on $head in $url"
done <<<"$results"

while IFS=$'\t' read -r job conclusion url; do
    mkdir -p ".build/passed/$job"
    echo "${url%/job/*}" >".build/passed/$job/run"
    echo "$job passed on $head, the head of #$number with the same tree, in $url, so this run skips it." | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
done <<<"$results"
echo "reuse=true" >>"${GITHUB_OUTPUT:-/dev/null}"
