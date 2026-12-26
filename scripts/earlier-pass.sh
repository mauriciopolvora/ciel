#!/bin/bash
set -euo pipefail

usage='Usage: GITHUB_REPOSITORY=<owner/repo> GITHUB_RUN_ID=<run id> earlier-pass.sh <head sha> <job>...
Passes when the newest finished run of each job on the head, in an earlier pull_request run of
checks.yml, passed. Then it writes reuse=true to GITHUB_OUTPUT. A failed, cancelled or missing
result fails it. An edit of the title or the body of a pull request changes no file, so its run
calls this instead of running the macOS jobs again.'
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
done <<<"$results"
[[ "$failed" -eq 0 ]] || exit 1
echo "reuse=true" >>"${GITHUB_OUTPUT:-/dev/null}"
