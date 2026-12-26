#!/bin/bash
set -euo pipefail

usage='Usage: GITHUB_REPOSITORY=<owner/repo> GITHUB_RUN_ID=<run id> earlier-pass.sh <head sha> <job>...
Passes when the newest finished run of each job on the head, in an earlier pull_request run of
checks.yml, passed. Then it writes reuse=true to GITHUB_OUTPUT. A failed or cancelled result fails
it. When no run finished a job on the head, it passes and writes nothing, so the run checks the
head as a push does: an edit right after a push replaces the pending run of the push, and then no
other run checks the head. An edit of the title or the body of a pull request changes no file, so
its run calls this instead of running the macOS jobs again.'
status=0
results="$(bash "$(dirname "$0")/job-results.sh" "$@")" || status=$?
if [[ "$status" -eq 64 ]]; then
    printf '%s\n' "$usage" >&2
    exit 64
elif [[ "$status" -ne 0 ]]; then
    echo "::error::Could not read the earlier results from the GitHub API, so this edit reuses no result and fails. Edit the pull request again, or push a commit." >&2
    exit 1
fi
head="$1"

failed=0
missing=0
passes=""
while IFS=$'\t' read -r job conclusion url; do
    case "$conclusion" in
    success)
        passes+="$job passed on $head in $url, so this edit skips it."$'\n'
        ;;
    none)
        echo "No earlier pull_request run of checks.yml finished $job on $head."
        missing=1
        ;;
    *)
        echo "::error::$job ended with $conclusion on $head in $url, and an edit of the title or the body does not run it again. Fix the cause and push a commit."
        failed=1
        ;;
    esac
done <<<"$results"
[[ "$failed" -eq 0 ]] || exit 1
if [[ "$missing" -eq 1 ]]; then
    echo "So this run reuses no result of an earlier run and checks $head as a push does." | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
    exit 0
fi
printf '%s' "$passes" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
echo "reuse=true" >>"${GITHUB_OUTPUT:-/dev/null}"
