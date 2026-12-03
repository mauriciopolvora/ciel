#!/bin/bash
set -euo pipefail
if [[ $# -ne 2 ]]; then
    printf 'Usage: bash scripts/mutant-result.sh <mutant id> <log of its failed test run>\nPrints what caught the mutant. Exits 1 when no test failed and no Swift source failed to compile.\n' >&2
    exit 64
fi
id="$1"
plain="$(sed $'s/\x1b\\[[0-9;]*m//g' "$2")"
error="$(grep -E '/(Sources|Tests)/[^:]*\.swift:[0-9]+:[0-9]+: error: ' <<<"$plain" | grep -v '/\.build/' |
    grep -m1 -oE '[^/]+\.swift:[0-9]+:[0-9]+: error: .*' || true)"
failed="$(sed -nE '/^✘ Test run with /d; s/^✘ Test (.*) failed after .*/\1/p' <<<"$plain" | sort -u)"
if [[ -n "$error" ]]; then
    printf 'caught: compile fail `%s`\n' "$error"
elif [[ -n "$failed" ]]; then
    printf 'caught: %s test(s) fail, including `%s`\n' "$(wc -l <<<"$failed" | tr -d ' ')" "$(head -1 <<<"$failed")"
else
    printf 'NOT TESTED: no test failed and no Swift source failed to compile, so the run proves nothing. The first error is `%s`. See .build/mutants/%s.log\n' \
        "$(grep -m1 -iE 'error|undefined' <<<"$plain" || echo none)" "$id"
    exit 1
fi
