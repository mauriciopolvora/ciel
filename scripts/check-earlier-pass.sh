#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-earlier-pass.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
head=0123456789abcdef0123456789abcdef01234567

mkdir "$scratch/bin"
cat >"$scratch/bin/gh" <<'GH'
#!/bin/bash
set -euo pipefail
[[ "$1 $2" == "api --paginate" && "$4" == --jq ]] || { echo "fake gh: unexpected $*" >&2; exit 1; }
[[ -z "${API_FAILS:-}" ]] || { echo "fake gh: HTTP 502" >&2; exit 1; }
case "$3" in
"repos/owner/repo/actions/workflows/checks.yml/runs?event=pull_request&head_sha=$HEAD&per_page=100")
    jq -c '{workflow_runs: [.[] | {id: .run, head_sha: .sha}] | unique}' "$JOBS" | jq -r "$5"
    ;;
repos/owner/repo/actions/runs/*/jobs\?filter=all\&per_page=100)
    run="${3#repos/owner/repo/actions/runs/}"
    jq -c --argjson run "${run%%/*}" '{jobs: [.[] | select(.run == $run) | {id, name, conclusion, html_url: "https://example/\(.id)"}]}' "$JOBS" | jq -r "$5"
    ;;
*) echo "fake gh: unexpected path $3" >&2; exit 1 ;;
esac
GH
chmod +x "$scratch/bin/gh"

# The first argument is the exit status. full is a status of 0 with no reuse, so the run checks the head in full.
expect() {
    local want="$1" name="$2" text="$3" jobs="$4" reuse="" output status=0
    shift 4
    [[ "$want" != 0 ]] || reuse=reuse=true
    [[ "$want" != full ]] || want=0
    jq -Rn '[inputs | select(length > 0) | split(" ") | {run: (.[0] | tonumber), sha: .[1], id: (.[2] | tonumber), name: .[3], conclusion: (.[4] | if . == "null" then null else . end)}]' \
        <<<"$jobs" >"$scratch/jobs.json"
    : >"$scratch/output"
    output="$(PATH="$scratch/bin:$PATH" JOBS="$scratch/jobs.json" HEAD="$head" GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=9 \
        GITHUB_OUTPUT="$scratch/output" GITHUB_STEP_SUMMARY=/dev/null bash scripts/earlier-pass.sh "$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* || "$(cat "$scratch/output")" != "$reuse" ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". GITHUB_OUTPUT has "%s", expected "%s". Output:\n%s\n' \
            "$name" "$status" "$want" "$text" "$(cat "$scratch/output")" "$reuse" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "each job passed" "mutants-1 passed on $head in https://example/2" "
1 $head 1 check success
1 $head 2 mutants-1 success
1 $head 3 gate success" "$head" check mutants-1
expect 1 "a failed job" "check ended with failure on $head in https://example/1" "
1 $head 1 check failure
1 $head 2 mutants-1 success" "$head" check mutants-1
expect 0 "a failure that a later attempt fixed" "check passed on $head in https://example/5" "
1 $head 1 check failure
1 $head 5 check success" "$head" check
expect 1 "a pass that a later run on a new base failed" "check ended with failure on $head in https://example/7" "
1 $head 1 check success
4 $head 7 check failure" "$head" check
expect 0 "a pass of the same tree after a failure on another base" "check passed on $head in https://example/9" "
1 $head 1 check success
4 $head 7 check failure
6 $head 9 check success" "$head" check
expect 1 "a cancelled job" "check ended with cancelled" "
1 $head 1 check success
4 $head 7 check cancelled" "$head" check
expect 1 "a job that timed out" "check ended with timed_out" "
1 $head 1 check timed_out" "$head" check
expect 0 "a skipped job after a pass" "check passed on $head in https://example/1" "
1 $head 1 check success
4 $head 7 check skipped" "$head" check
expect 1 "a skipped job after a failure" "check ended with failure" "
1 $head 1 check failure
4 $head 7 check skipped" "$head" check
expect full "a head with no run, as after an edit that replaced the pending run of a push" "checks $head as a push does" "" "$head" check mutants-1
expect full "a job of this run" "No earlier pull_request run of checks.yml finished check" "
9 $head 1 check success" "$head" check
expect full "a job that has not finished" "No earlier pull_request run of checks.yml finished check" "
1 $head 1 check null" "$head" check
expect full "a pass on another head" "No earlier pull_request run of checks.yml finished check" "
1 fedcba9876543210fedcba9876543210fedcba98 1 check success" "$head" check
expect full "a job that never ran next to a pass" "finished dead-code" "
1 $head 1 check success" "$head" check dead-code
expect full "a pass after a job that never ran" "finished dead-code" "
1 $head 1 check success" "$head" dead-code check
expect 1 "a job that never ran next to a failure" "check ended with failure on $head in https://example/1" "
1 $head 1 check failure" "$head" check dead-code
expect 1 "a failure next to a job that never ran" "check ended with failure on $head in https://example/1" "
1 $head 1 check failure" "$head" dead-code check
API_FAILS=1 expect 1 "an API error" "Could not read repos/owner/repo/actions/workflows/checks.yml" "
1 $head 1 check success" "$head" check
expect 64 "a short sha" "Usage:" "" 0123456 check
expect 64 "no job" "Usage:" "" "$head"

if [[ "$failures" -gt 0 ]]; then
    echo "check-earlier-pass: $failures case(s) failed. Fix scripts/earlier-pass.sh so an edit reuses only the newest finished pass of each job on its head, fails on a failed job, and checks a head with no result in full." >&2
    exit 1
fi
echo "check-earlier-pass: ok"
