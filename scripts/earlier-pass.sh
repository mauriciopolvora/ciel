#!/bin/bash
set -euo pipefail

usage='Usage: GITHUB_REPOSITORY=<owner/repo> GITHUB_RUN_ID=<run id> earlier-pass.sh <head sha> <job>...
Passes when the newest finished run of each job on the head, in an earlier pull_request run of
checks.yml, passed. Then it writes reuse=true to GITHUB_OUTPUT. A failed, cancelled or missing
result fails it. An edit of the title or the body of a pull request changes no file, so its run
calls this instead of running the macOS jobs again.'
if [[ $# -lt 2 || ! "$1" =~ ^[0-9a-f]{40}$ || ! "${GITHUB_REPOSITORY:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || ! "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$usage" >&2
    exit 64
fi
head="$1"
shift
repo="$GITHUB_REPOSITORY"

api() {
    gh api --paginate "$1" --jq "$2" ||
        { echo "::error::Could not read $1 from the GitHub API, so this edit reuses no result and fails. Edit the pull request again, or push a commit." >&2; exit 1; }
}

runs="$(api "repos/$repo/actions/workflows/checks.yml/runs?event=pull_request&head_sha=$head&per_page=100" \
    ".workflow_runs[] | select(.head_sha == \"$head\" and .id != $GITHUB_RUN_ID) | .id")"
jobs=""
for run in $runs; do
    jobs+="$(api "repos/$repo/actions/runs/$run/jobs?filter=all&per_page=100" '.jobs[] | {id, name, conclusion, url: .html_url}')"$'\n'
done
# WARNING: job ids grow, so the highest id is the newest attempt. A skipped job judged nothing, so only a later finished job counts.
verdicts="$(jq -rs --args '. as $jobs | $ARGS.positional[] as $want
    | ($jobs | map(select(.name == $want and .conclusion != null and .conclusion != "skipped")) | max_by(.id)) as $last
    | [$want, ($last.conclusion // "none"), ($last.url // "")] | @tsv' "$@" <<<"$jobs")"

failed=0
while IFS=$'\t' read -r job conclusion url; do
    case "$conclusion" in
    success)
        echo "$job passed on $head in $url, so this edit skips it." | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
        ;;
    none)
        echo "::error::No earlier pull_request run of checks.yml finished $job on $head, and an edit of the title or the body does not run it. Push a commit to check this head."
        failed=1
        ;;
    *)
        echo "::error::$job ended with $conclusion on $head in $url, and an edit of the title or the body does not run it again. Fix the cause and push a commit."
        failed=1
        ;;
    esac
done <<<"$verdicts"
[[ "$failed" -eq 0 ]] || exit 1
echo "reuse=true" >>"${GITHUB_OUTPUT:-/dev/null}"
