#!/bin/bash
set -euo pipefail
if [[ $# -ne 4 || ! "$4" =~ ^[0-9]+$ ]]; then
    printf 'Usage: bash scripts/mutant-result.sh <mutant id> <log of its test run> <scratch checkout> <exit status of the run>\nPrints what the run proves. Exits 0 when a completed test run that exited 1 named a failed test, 2 when a Swift file under Sources or Tests of the scratch checkout failed to compile, 3 when a completed test run that exited 0 passed at least one test and failed none, and 1 when the run proves nothing.\n' >&2
    exit 64
fi
trap 'printf "NOT TESTED: line %s of scripts/mutant-result.sh failed, so the run was not classified\n" "$LINENO"; exit 1' ERR
id="$1"
status="$4"
if ! plain="$(sed $'s/\x1b\\[[0-9;]*m//g' "$2" 2>/dev/null)"; then
    printf 'NOT TESTED: the log %s could not be read\n' "$2"
    exit 1
fi
not_tested() {
    printf 'NOT TESTED: %s, so the run proves nothing. The first error is `%s`. See .build/mutants/%s.log\n' \
        "$1" "$(grep -m1 -iE 'error|undefined' <<<"$plain" || echo none)" "$id"
    exit 1
}
((status <= 128)) || not_tested "the run ended with exit status $status, from a signal"
if ((status != 0)); then
    error="$(sources="$3/Sources/" tests="$3/Tests/" awk '
        (index($0, ENVIRON["sources"]) == 1 || index($0, ENVIRON["tests"]) == 1) && match($0, /[^\/]+\.swift:[0-9]+:[0-9]+: error: .*/) {
            print substr($0, RSTART)
            exit
        }' <<<"$plain")"
    if [[ -n "$error" ]]; then
        printf 'compile fail `%s`\n' "$error"
        exit 2
    fi
fi
stopped="$(grep -m1 -E '^error: Exited with ' <<<"$plain" || true)"
[[ -z "$stopped" ]] || not_tested "the test runner stopped with \`$stopped\`"
if grep -q "^Test Suite 'All tests' started" <<<"$plain" && ! grep -qE "^Test Suite 'All tests' (passed|failed) at" <<<"$plain"; then
    not_tested 'the XCTest run did not finish'
fi
state="$(sed -nE 's/^(✔|✘) Test run with [0-9]+ tests?( in [0-9]+ suites?)? (passed|failed) after .*/\3/p' <<<"$plain" | tail -1)"
[[ -n "$state" ]] || not_tested 'no Swift Testing run finished'
if ((status == 0)); then
    [[ "$state" == passed ]] || not_tested "the run exited 0 but its test run $state"
    passed="$(sed -nE '/^✔ Test run with /d; /^✔ Test .+ passed after /p' <<<"$plain" | wc -l | tr -d ' ')"
    ((passed > 0)) || not_tested 'no test passed, so every test was skipped or none ran'
    printf 'SURVIVED: %s tests passed, none failed\n' "$passed"
    exit 3
fi
((status == 1)) || not_tested "the run exited $status, not the 1 of a failed test"
failed="$(sed -nE '/^✘ Test run with /d; s/^✘ Test (.+) failed after [0-9.]+ seconds( with [0-9]+ [^"]*)?\.$/\1/p; s/^✘ Test ([^ "]+\)|"[^"]*") recorded an issue .*/\1/p' <<<"$plain" |
    sed -E 's/ with [0-9]+ test cases?$//' | sort -u)"
[[ "$state" == failed && -n "$failed" ]] || not_tested "the run exited 1 but no test of a failed test run failed"
printf 'caught: %s test(s) fail, including `%s`\n' "$(wc -l <<<"$failed" | tr -d ' ')" "$(head -1 <<<"$failed")"
