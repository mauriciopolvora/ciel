#!/bin/bash
set -euo pipefail

usage='Usage: GITHUB_REPOSITORY=<owner/repo> GITHUB_RUN_ID=<run id> [RESULTS_OF_REPOSITORY=<owner/repo> RESULTS_OF_BRANCH=<branch>] job-results.sh <head sha> <job>...
Prints one line for each job: its name, its conclusion and its URL, with tabs between them. It reads
the newest finished run of the job on the head, in an earlier pull_request run of checks.yml. The
conclusion is none when no run finished the job. With RESULTS_OF_REPOSITORY and
RESULTS_OF_BRANCH, it reads only the runs of that branch of that repo. It fails when it cannot read the GitHub API.'
if [[ $# -lt 2 || ! "$1" =~ ^[0-9a-f]{40}$ || ! "${GITHUB_REPOSITORY:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || ! "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ || ! "${RESULTS_OF_REPOSITORY:-a/b}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || ! "${RESULTS_OF_BRANCH:-a}" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    printf '%s\n' "$usage" >&2
    exit 64
fi
head="$1"
shift
repo="$GITHUB_REPOSITORY"
of="${RESULTS_OF_REPOSITORY:-}"
branch="${RESULTS_OF_BRANCH:-}"

api() {
    gh api --paginate "$1" --jq "$2" || { echo "Could not read $1 from the GitHub API." >&2; exit 1; }
}

runs="$(api "repos/$repo/actions/workflows/checks.yml/runs?event=pull_request&head_sha=$head&per_page=100" \
    ".workflow_runs[] | select(.head_sha == \"$head\" and .id != $GITHUB_RUN_ID and (\"$of\" == \"\" or .head_repository.full_name == \"$of\") and (\"$branch\" == \"\" or .head_branch == \"$branch\")) | .id")"
jobs=""
for run in $runs; do
    jobs+="$(api "repos/$repo/actions/runs/$run/jobs?filter=all&per_page=100" '.jobs[] | {id, name, conclusion, url: .html_url}')"$'\n'
done
# WARNING: job ids grow, so the highest id is the newest attempt. A skipped job judged nothing, so only a later finished job counts.
jq -rs --args '. as $jobs | $ARGS.positional[] as $want
    | ($jobs | map(select(.name == $want and .conclusion != null and .conclusion != "skipped")) | max_by(.id)) as $last
    | [$want, ($last.conclusion // "none"), ($last.url // "")] | @tsv' "$@" <<<"$jobs"
