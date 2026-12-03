#!/bin/bash
set -euo pipefail
if [[ $# -ne 4 || ! "$4" =~ ^[0-9]+$ ]]; then
    printf 'Usage: bash scripts/mutant-result.sh <mutant id> <log of its test run> <scratch checkout> <exit status of the run>\nPrints what the run proves. Exits 0 when a completed test run named a failed test, 2 when a Swift file under Sources or Tests of the scratch checkout failed to compile, 3 when every test of a completed run passed, and 1 when the run proves nothing.\n' >&2
    exit 64
fi
id="$1"
work="$3"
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
if ((status != 0)); then
    error="$(awk -v sources="$work/Sources/" -v tests="$work/Tests/" '
        (index($0, sources) == 1 || index($0, tests) == 1) && match($0, /[^\/]+\.swift:[0-9]+:[0-9]+: error: .*/) {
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
summary="$(sed -nE 's/^(✔|✘) Test run with ([0-9]+) tests?( in [0-9]+ suites?)? (passed|failed) after .*/\2 \4/p' <<<"$plain" | tail -1)"
[[ -n "$summary" ]] || not_tested 'no Swift Testing run finished'
count="${summary% *}"
state="${summary#* }"
((count > 0)) || not_tested 'the test run had 0 tests'
if ((status == 0)); then
    [[ "$state" == passed ]] || not_tested "the run exited 0 but its test run $state"
    printf 'SURVIVED: all %s tests passed\n' "$count"
    exit 3
fi
failed="$(sed -nE '/^✘ Test run with /d; s/^✘ Test (.*) failed after .*/\1/p' <<<"$plain" | sort -u)"
[[ "$state" == failed && -n "$failed" ]] || not_tested "the run exited $status but no test of a failed test run failed"
printf 'caught: %s test(s) fail, including `%s`\n' "$(wc -l <<<"$failed" | tr -d ' ')" "$(head -1 <<<"$failed")"
