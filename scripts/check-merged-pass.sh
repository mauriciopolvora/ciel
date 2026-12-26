#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
root="$PWD"
scratch="$(mktemp -d "$PWD/.build/check-merged-pass.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0
head=0123456789abcdef0123456789abcdef01234567

git init -q "$scratch/repo"
cd "$scratch/repo"
commit() { git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m "$1"; }
echo one >file && git add file && commit "the commit before the merge"
parent="$(git rev-parse HEAD)"
echo two >file && git add file && commit "the merge"
sha="$(git rev-parse HEAD)"
tree="$(git rev-parse 'HEAD^{tree}')"

mkdir "$scratch/bin"
cat >"$scratch/bin/gh" <<'GH'
#!/bin/bash
set -euo pipefail
[[ "$1" == api ]] || { echo "fake gh: unexpected $*" >&2; exit 1; }
shift
[[ "$1" != --paginate ]] || shift
[[ $# -eq 3 && "$2" == --jq ]] || { echo "fake gh: unexpected $*" >&2; exit 1; }
[[ -z "${API_FAILS:-}" || "$1" != *"$API_FAILS"* ]] || { echo "fake gh: HTTP 502" >&2; exit 1; }
case "$1" in
"repos/owner/repo/commits/$GITHUB_SHA/pulls?per_page=100") printf '%s' "$PULLS" ;;
"repos/owner/repo/pulls?state=all&head=owner:feature&per_page=100") printf '%s' "$BRANCH_PULLS" ;;
"repos/owner/repo/git/commits/$HEAD") printf '{"tree": {"sha": "%s"}}' "$HEAD_TREE" ;;
"repos/owner/repo/compare/$PARENT...$HEAD?per_page=1") printf '{"behind_by": %s}' "$BEHIND" ;;
"repos/owner/repo/issues/7/events?per_page=100") printf '[{"event": "closed"}, {"event": "%s"}]' "$EVENT" ;;
"repos/owner/repo/actions/workflows/checks.yml/runs?event=pull_request&head_sha=$HEAD&per_page=100") printf '{"workflow_runs": [{"id": 1, "head_sha": "%s", "head_branch": "%s", "head_repository": %s}]}' "$HEAD" "$RUN_BRANCH" "$RUN_REPO" ;;
"repos/owner/repo/actions/runs/1/jobs?filter=all&per_page=100") printf '{"jobs": %s}' "$JOBS" ;;
*) echo "fake gh: unexpected path $1" >&2; exit 1 ;;
esac | jq -r "$3"
GH
chmod +x "$scratch/bin/gh"

pull() { jq -nc --arg merge "$1" --arg repo "$2" --arg head "$head" '{number: 7, merged_at: "2026-12-25T00:00:00Z", merge_commit_sha: $merge, head: {sha: $head, ref: "feature", repo: {full_name: $repo}}, base: {ref: "main"}}'; }
job() { jq -nc --argjson id "$1" --arg name "$2" --arg conclusion "$3" '{id: $id, name: $name, conclusion: (if $conclusion == "null" then null else $conclusion end), html_url: "https://example/runs/1/job/\($id)"}'; }
merged="$(pull "$sha" owner/repo)"
check="$(job 1 check success)"
passes="[$check, $(job 2 dead-code success)]"

# WARNING: a case with no reuse must also leave no record, because the workflow saves the record as a pass of main.
expect() {
    local want="$1" name="$2" text="$3" work output status=0 records=""
    shift 3
    case_number=$((case_number + 1))
    work="$scratch/$case_number"
    git clone -q "${CLONE_ARGS[@]}" "file://$scratch/repo" "$work"
    : >"$scratch/output"
    output="$(cd "$work" && env PATH="$scratch/bin:$PATH" GITHUB_REPOSITORY=owner/repo GITHUB_REF_NAME=main GITHUB_SHA="$sha" GITHUB_RUN_ID=9 \
        GITHUB_OUTPUT="$scratch/output" GITHUB_STEP_SUMMARY="$work/summary" HEAD="$head" PARENT="$parent" \
        PULLS="[$merged]" HEAD_TREE="$tree" BEHIND=0 EVENT=merged RUN_REPO='{"full_name": "owner/repo"}' RUN_BRANCH=feature \
        BRANCH_PULLS='[{"number": 7, "head": {"ref": "feature"}}]' JOBS="$passes" "$@" bash "$root/scripts/merged-pass.sh" check dead-code 2>&1)" || status=$?
    [[ ! -d "$work/.build" ]] || records="$(cd "$work/.build/passed" && grep -r . . | sort)"
    if [[ "$status" -ne 0 || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected 0 with "%s". Output:\n%s\n' "$name" "$status" "$text" "$output"
        failures=$((failures + 1))
    elif [[ "$want" == reuse && ("$(cat "$scratch/output")" != reuse=true || "$(cat "$work/summary")" != "$output" ||
        "$records" != $'./check/run:https://example/runs/1\n./dead-code/run:https://example/runs/1') ]]; then
        printf 'FAIL %s: wrote "%s" to GITHUB_OUTPUT and the records "%s". Output:\n%s\n' "$name" "$(cat "$scratch/output")" "$records" "$output"
        failures=$((failures + 1))
    elif [[ "$want" == full && (-s "$scratch/output" || -n "$records" || "$output" != *"This run reuses no result of a pull request, because "*) ]]; then
        printf 'FAIL %s: wrote "%s" to GITHUB_OUTPUT and the records "%s", expected nothing. Output:\n%s\n' "$name" "$(cat "$scratch/output")" "$records" "$output"
        failures=$((failures + 1))
    fi
}

CLONE_ARGS=(--depth 2)
expect reuse "the merged pull request passed" "check passed on $head, the head of #7 with the same tree, in https://example/runs/1/job/1"
expect reuse "a failure that a later attempt fixed" "in https://example/runs/1/job/3" JOBS="[$(job 1 check failure), $(job 3 check success), $(job 2 dead-code success)]"
expect reuse "another pull request that only has the commit" "check passed" PULLS="[$merged, $(pull "$parent" owner/repo)]"
expect full "a fork head" "is in fork/repo, not in owner/repo" PULLS="[$(pull "$sha" fork/repo)]"
expect full "a deleted fork" "is in a deleted repo" PULLS="[$(jq -c '.head.repo = null' <<<"$merged")]"
expect full "a pull request into another branch" "#7 was merged into release, not into main" PULLS="[$(jq -c '.base.ref = "release"' <<<"$merged")]"
expect full "a result of a run of a fork" "no pull_request run of checks.yml finished check" RUN_REPO='{"full_name": "fork/repo"}'
expect full "a result of a run of a deleted fork" "no pull_request run of checks.yml finished check" RUN_REPO=null
expect full "a result of a run of another branch" "no pull_request run of checks.yml finished check" RUN_BRANCH=other
expect full "a branch with a second pull request" "the branch feature of #7 had 2 pull requests" BRANCH_PULLS='[{"number": 7, "head": {"ref": "feature"}}, {"number": 8, "head": {"ref": "feature"}}]'
expect full "a branch name that the script does not read" "the branch name of #7 has a character" PULLS="[$(jq -c '.head.ref = "a\"b"' <<<"$merged")]"
expect full "no pull request" "no merged pull request made $sha" PULLS="[]"
expect full "a pull request that made another commit" "no merged pull request made $sha" PULLS="[$(pull "$parent" owner/repo)]"
expect full "a pull request that is not merged" "no merged pull request made $sha" PULLS="[$(jq -c '.merged_at = null' <<<"$merged")]"
expect full "two pull requests" "more than one merged pull request" PULLS="[$merged, $merged]"
expect full "another tree" "has the tree $parent" HEAD_TREE="$parent"
expect full "a head behind the commit before the merge" "is 2 commits behind $parent" BEHIND=2
expect full "a base that changed" "the base of #7 changed" EVENT=base_ref_changed
expect full "a base that GitHub changed" "the base of #7 changed" EVENT=automatic_base_change_succeeded
expect full "a failed job" "dead-code ended with failure" JOBS="[$check, $(job 2 dead-code failure)]"
expect full "a cancelled job" "dead-code ended with cancelled" JOBS="[$check, $(job 2 dead-code cancelled)]"
expect full "a pass that a later run failed" "dead-code ended with failure" JOBS="[$check, $(job 2 dead-code success), $(job 3 dead-code failure)]"
expect full "a job that was only skipped" "finished dead-code" JOBS="[$check, $(job 2 dead-code skipped)]"
expect full "a job that has not finished" "finished dead-code" JOBS="[$check, $(job 2 dead-code null)]"
expect full "a job that never ran" "finished dead-code" JOBS="[$check]"
for path in /pulls "pulls?state" /git/commits/ /compare/ /events /workflows/ /jobs; do
    expect full "an API error on $path" "because the GitHub API did not" API_FAILS="$path"
done
CLONE_ARGS=(--depth 1)
expect full "a checkout with no parent" "does not have the parent of $sha"

status=0
GITHUB_REPOSITORY=owner/repo GITHUB_REF_NAME=main GITHUB_SHA="$sha" GITHUB_RUN_ID=9 bash "$root/scripts/merged-pass.sh" >/dev/null 2>&1 || status=$?
[[ "$status" -eq 64 ]] || { echo "FAIL no job: exit $status, expected 64"; failures=$((failures + 1)); }

if [[ "$failures" -gt 0 ]]; then
    echo "check-merged-pass: $failures case(s) failed. Fix scripts/merged-pass.sh so a push to main reuses only the results of the one merged pull request that checked the same tree." >&2
    exit 1
fi
echo "check-merged-pass: ok"
