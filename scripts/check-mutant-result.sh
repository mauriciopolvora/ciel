#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-mutant-result.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
work=/private/var/folders/9d/T/ciel-mutants.HFYJJy
fails=0

fail() {
    printf 'check-mutant-result: %s\n' "$1" >&2
    fails=$((fails + 1))
}

expect() {
    local name="$1" status="$2" code_want="$3" want="$4" got code=0
    got="$(bash scripts/mutant-result.sh M5 "$scratch/$name.log" "$work" "$status")" || code=$?
    if [[ "$code" != "$code_want" || "$got" != "$want"* ]]; then
        fail "$name: want exit $code_want and \"$want...\", got exit $code and \"$got\""
    fi
}

xctest="Test Suite 'All tests' started at 2026-12-03 12:22:34.541.
Test Suite 'All tests' passed at 2026-12-03 12:22:34.549.
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.009) seconds
◇ Test run started."

cat >"$scratch/tests.log" <<LOG
Build complete! (5.73s)
$xctest
✘ Test everyShippedEntryIDStillResolves() recorded an issue at SavedDataTests.swift:12:9: Expectation failed
✘ Test everyShippedEntryIDStillResolves() failed after 0.002 seconds with 1 issue.
✘ Test utilityIDsAreStable() failed after 0.001 seconds with 1 issue.
✘ Test run with 460 tests failed after 5.679 seconds with 2 issues.
LOG
expect tests 1 0 'caught: 2 test(s) fail, including `everyShippedEntryIDStillResolves()`'

sed 's/460 tests failed/460 tests in 61 suites failed/' "$scratch/tests.log" >"$scratch/suites.log"
expect suites 1 0 'caught: 2 test(s) fail'

cat >"$scratch/issue-only.log" <<LOG
$xctest
✘ Test recordingAShortcutSpotlightHoldsKeepsTheOldOneUntilSpotlightLetsGo() recorded an issue at SettingsSpotlightTests.swift:18:13: Expectation failed: (opened → ["a"]) == (["b"])
✘ Suite SettingsSpotlightTests failed after 7.896 seconds with 1 issue.
✘ Test run with 597 tests failed after 9.216 seconds with 1 issue.
LOG
expect issue-only 1 0 'caught: 1 test(s) fail, including `recordingAShortcutSpotlightHoldsKeepsTheOldOneUntilSpotlightLetsGo()`'

cat >"$scratch/issue-text.log" <<LOG
$xctest
✘ Test skip() skipped: "Updater recorded an issue"
✘ Test known() recorded a known issue with 1 argument x → "Updater recorded an issue" at Example.swift:10:5: Expectation failed
✘ Test "A job recorded an issue" recorded an issue at Example.swift:10:5: Expectation failed
✘ Test "A job recorded an issue" failed after 0.001 seconds with 1 issue.
✘ Test foo(x:) recorded an issue with 1 argument x → "operation failed after timeout" at Example.swift:10:5: Expectation failed
✘ Test foo(x:) failed after 0.001 seconds with 1 issue.
✘ Test "Opens "Settings"" recorded an issue at Example.swift:10:5: Expectation failed
✘ Test "Opens "Settings"" failed after 0.001 seconds with 2 issues (including 1 known issue).
✘ Test bar(y:) recorded an issue with 1 argument y → 2 at Example.swift:10:5: Expectation failed
✘ Test bar(y:) with 3 test cases failed after 0.001 seconds with 1 issue.
✘ Test run with 6 tests failed after 0.002 seconds with 4 issues.
LOG
expect issue-text 1 0 'caught: 4 test(s) fail, including `"A job recorded an issue"`'

cat >"$scratch/passed.log" <<LOG
$xctest
◇ Test everyShippedEntryIDStillResolves() started.
✘ Suite SpeechBenchTests skipped.
✘ Test benchmark() skipped.
✔ Test everyShippedEntryIDStillResolves() passed after 0.002 seconds.
✔ Test "A frame that is still moving does not retry" passed after 0.001 seconds.
✔ Suite "File index store" passed after 9.835 seconds.
✔ Test run with 3 tests passed after 9.962 seconds.
LOG
expect passed 0 3 'SURVIVED: 2 tests passed, none failed'
cp "$scratch/passed.log" "$scratch/passed-but-failed-exit.log"
expect passed-but-failed-exit 1 1 'NOT TESTED: the run exited 1 but no test of a failed test run failed'

cat >"$scratch/skipped.log" <<LOG
$xctest
✘ Suite MeaningEmbedderTests skipped.
✘ Test benchmark() skipped.
✘ Test releaseToPaste() skipped.
✔ Test run with 2 tests passed after 0.001 seconds.
LOG
expect skipped 0 1 'NOT TESTED: no test passed, so every test was skipped or none ran'
cp "$scratch/tests.log" "$scratch/exit-2.log"
expect exit-2 2 1 'NOT TESTED: the run exited 2, not the 1 of a failed test'

printf 'Build complete! (5.73s)\n' >"$scratch/empty.log"
expect empty 0 1 'NOT TESTED: no Swift Testing run finished'

cat "$scratch/tests.log" >"$scratch/crash-after-summary.log"
printf 'error: Exited with unexpected signal code 11\n' >>"$scratch/crash-after-summary.log"
expect crash-after-summary 1 1 'NOT TESTED: the test runner stopped with `error: Exited with unexpected signal code 11`'

cat >"$scratch/xctest-stopped.log" <<'LOG'
Test Suite 'All tests' started at 2026-12-03 12:22:34.541.
✘ Test everyShippedEntryIDStillResolves() failed after 0.002 seconds with 1 issue.
✘ Test run with 460 tests failed after 5.679 seconds with 1 issue.
LOG
expect xctest-stopped 1 1 'NOT TESTED: the XCTest run did not finish'

cat >"$scratch/compile.log" <<LOG
error: emit-module command failed with exit code 1 (use -v to see invocation)
$work/Sources/Ciel/Shortcuts/SpotlightShortcuts.swift:7:39: error: incorrect argument label in call (have 'keyCode:modifiers:', expected 'code:modifiers:')
error: fatalError
LOG
expect compile 1 2 "compile fail \`SpotlightShortcuts.swift:7:39: error: incorrect argument label in call (have 'keyCode:modifiers:', expected 'code:modifiers:')\`"

printf '\033[1m%s/Tests/CielAppTests/App/MotionTests.swift:3:1: error: a/b\033[0m\n' "$work" >"$scratch/colored.log"
expect colored 1 2 'compile fail `MotionTests.swift:3:1: error: a/b`'

cat >"$scratch/outside.log" <<'LOG'
/Users/runner/work/ciel/ciel/Sources/Ciel/App/UpdateController.swift:1:8: error: no such module 'Sparkle'
error: fatalError
LOG
expect outside 1 1 'NOT TESTED:'

cat >"$scratch/link.log" <<'LOG'
[22/27] Write Objects.LinkFileList
error: link command failed with exit code 1 (use -v to see invocation)
Undefined symbols for architecture arm64:
  "CielApp.PreferencesController.announce.getter : @Swift.MainActor @Sendable (Swift.String) -> ()", referenced from:
      full type metadata for CielApp.OnboardingController in OnboardingController.swift.o
ld: symbol(s) not found for architecture arm64
error: fatalError
LOG
expect link 1 1 'NOT TESTED: no Swift Testing run finished, so the run proves nothing. The first error is `error: link command failed'

cat >"$scratch/dependency.log" <<LOG
$work/.build/checkouts/Sparkle/Sources/Sparkle.swift:1:1: error: cannot find 'x' in scope
error: fatalError
LOG
expect dependency 1 1 'NOT TESTED:'

mkdir -p "$scratch/broken"
printf '#!/bin/bash\nexit 2\n' >"$scratch/broken/awk"
chmod +x "$scratch/broken/awk"
cp "$scratch/compile.log" "$scratch/awk-fails.log"
PATH="$scratch/broken:$PATH" expect awk-fails 1 1 'NOT TESTED: line '

backslash='/private/var/folders/9d/T/ciel\tmutants.HFYJJy'
printf '%s/Sources/Ciel/App/A.swift:1:1: error: e\n' "$backslash" >"$scratch/backslash.log"
work="$backslash" expect backslash 1 2 'compile fail `A.swift:1:1: error: e`'
expect missing 1 1 'NOT TESTED: the log'

root="$scratch/root"
stub="$scratch/bin"
mkdir -p "$root/scripts" "$stub" "$scratch/tmp"
cp scripts/mutants.sh scripts/mutant-result.sh scripts/test.sh "$root/scripts/"
cp -R Sources "$root/"
total="$(grep -cE '^    "M[0-9]+\|' scripts/mutants.sh)"
cat >"$stub/xcrun" <<'STUB'
#!/bin/bash
echo /usr/bin/swiftc
STUB
cat >"$stub/swift" <<'STUB'
#!/bin/bash
if [[ "$1" == package ]]; then
    exit "${STUB_CLEAN_STATUS:-0}"
fi
runs=$(($(cat "$STUB_RUNS") + 1))
echo "$runs" >"$STUB_RUNS"
# WARNING: a lane that still has mutants left when it sees the failure of lane 2 is the case of a real run. So with STUB_LOAD_FIRST, the first test run of a mutant in lane 1 waits until lane 2 has failed.
if [[ -n "${STUB_LOAD_FIRST:-}" && $runs -gt 2 && ! -e "$STUB_RUNS.loaded" && "$PWD" == "$(cat "$STUB_RUNS.first")" ]]; then
    for _ in {1..100}; do [[ ! -e "$STUB_RUNS.loaded" ]] || break; sleep 0.1; done
    sleep 0.3
fi
if [[ "${STUB_MODE:-}" == named-fails-alone && " $* " == *" --filter "* ]]; then
    printf '✘ Test a() failed after 0.1 seconds with 1 issue.\n✘ Test run with 1 test failed after 0.1 seconds with 1 issue.\n'
    exit 1
elif [[ "${STUB_MODE:-}" == unrelated ]] && ((runs > 2)); then
    printf '%s/Sources/Ciel/App/UpdateController.swift:1:8: error: no such module '\''Sparkle'\''\n' "$PWD"
    exit 1
elif [[ -n "${STUB_LOAD:-}" && "$PWD" != "$(cat "$STUB_RUNS.first" 2>/dev/null || pwd | tee "$STUB_RUNS.first")" ]]; then
    : >"$STUB_RUNS.loaded"
    printf '✘ Test a() failed after 0.1 seconds.\n✘ Test run with 1 tests failed after 1.0 seconds with 1 issue.\n'
    exit 1
elif [[ "${STUB_MODE:-}" != survive ]] && grep -q horizontalFraction Sources/CielCore/LauncherPlacement.swift; then
    named=""
    [[ " $* " != *" --filter "* ]] || named="${*: -1}"
    [[ -z "$named" || -z "${STUB_FILTER:-}" ]] || printf '%s\n' "$named" >"$STUB_FILTER"
    case "${STUB_MODE:-link}${named:+ named}" in
        named-fails" named" | named-passes | named-finds-none)
            printf '✘ Test a() failed after 0.1 seconds with 1 issue.\n✘ Test run with 1 test failed after 0.1 seconds with 1 issue.\n'
            ;;
        named-passes" named") printf '✔ Test a() passed after 0.1 seconds.\n✔ Test run with 1 test passed after 0.1 seconds.\n' && exit 0 ;;
        named-finds-none" named") printf '✔ Test run with 0 tests passed after 0.1 seconds.\n' && exit 0 ;;
    esac
    case "${STUB_MODE:-link}" in
        link) printf 'error: link command failed with exit code 1 (use -v to see invocation)\n' ;;
        compile) printf '%s/Sources/CielCore/LauncherPlacement.swift:1:1: error: x\n' "$PWD" ;;
        signal) cat "$STUB_LOG" && kill -TERM $$ ;;
    esac
    exit 1
fi
((${STUB_TESTS:-1} == 0)) || printf '✔ Test a() passed after 0.1 seconds.\n'
printf '✔ Test run with %s tests passed after 1.0 seconds.\n' "${STUB_TESTS:-1}"
STUB
printf '#!/bin/bash\nexit 1\n' >"$stub/failing-mv"
# WARNING: lane 1 copies the checkout first, so the second copy is the one of lane 2.
printf '#!/bin/bash\necho x >>"$STUB_RUNS.rsync"\n(($(wc -l <"$STUB_RUNS.rsync") == 1)) || exit 1\nexec %q "$@"\n' "$(command -v rsync)" >"$stub/second-rsync-fails"
printf '#!/bin/bash\n%q "$@" || exit 1\nfor path; do [[ "$path" != */claimed ]] || chmod a-w "$path"; done\n' "$(command -v mkdir)" >"$stub/no-claim-mkdir"
chmod +x "$stub/xcrun" "$stub/swift" "$stub/failing-mv" "$stub/second-rsync-fails" "$stub/no-claim-mkdir"

run_mutants() {
    local name="$1" code_want="$2" want="$3" got code=0
    shift 3
    echo 0 >"$scratch/runs"
    rm -f "$scratch/runs.first" "$scratch/runs.rsync" "$scratch/runs.loaded"
    got="$(env "$@" STUB_RUNS="$scratch/runs" PATH="$stub:$PATH" TMPDIR="$scratch/tmp" bash "$root/scripts/mutants.sh" --shard "${SHARD:-1/$total}" ${LANES:+--lanes "$LANES"} 2>&1)" || code=$?
    mutants_output="$got"
    if [[ "$code" != "$code_want" || "$got" != *"$want"* ]]; then
        fail "mutants $name: want exit $code_want and \"$want\", got exit $code and \"$got\""
    fi
}

expect_runs() {
    [[ "$(cat "$scratch/runs")" == "$2" ]] || fail "mutants $1: want $2 test runs, the two of the baseline included, got $(cat "$scratch/runs")"
}

guard=testPlacementInTheStoredFormatStillRestores
run_mutants named-fails 0 '| M1 | Rename a LauncherPlacement field | caught: 1 test(s) fail, including `a()` |' STUB_MODE=named-fails STUB_FILTER="$scratch/filter"
expect_runs named-fails 3
[[ "$(cat "$scratch/filter")" == "(^|[./])($guard)\\(" ]] || fail "mutants named-fails: the run of the named tests got the filter \"$(cat "$scratch/filter")\""
run_mutants named-passes 0 "| M1 | Rename a LauncherPlacement field | caught: 1 test(s) fail, including \`a()\`, by the whole suite, because the tests that M1 names ($guard) passed: name the tests that fail on it in scripts/mutants.sh |" STUB_MODE=named-passes
expect_runs named-passes 4
run_mutants named-finds-none 0 "| M1 | Rename a LauncherPlacement field | caught: 1 test(s) fail, including \`a()\`, by the whole suite, because no test has a name that M1 names ($guard): name the tests that fail on it in scripts/mutants.sh |" STUB_MODE=named-finds-none
expect_runs named-finds-none 4
run_mutants named-fails-alone 1 'The tests that the mutants name must pass without a mutant when only they run.' STUB_MODE=named-fails-alone
run_mutants failed-clean 1 '| M1 | Rename a LauncherPlacement field | NOT TESTED: `swift package clean` failed, so no clean build ran.' STUB_CLEAN_STATUS=1
ln -s "$stub/failing-mv" "$stub/mv"
run_mutants failed-move 1 '| M1 | Rename a LauncherPlacement field | NOT TESTED: `mv` of .build/mutants/M1.log failed, so no clean build ran'
rm "$stub/mv"
run_mutants zero-baseline 1 'The unmutated suite must pass with at least one test before a mutant runs.' STUB_TESTS=0
run_mutants link-after-clean 1 '| M1 | Rename a LauncherPlacement field | NOT TESTED: no Swift Testing run finished, so the run proves nothing. The first error is `error: link command failed'
run_mutants compile 0 '| M1 | Rename a LauncherPlacement field | caught: compile fail `LauncherPlacement.swift:1:1: error: x`, confirmed by a clean build and a passing control build without the mutant |' STUB_MODE=compile
run_mutants unrelated 1 "| M1 | Rename a LauncherPlacement field | NOT TESTED: compile fail \`UpdateController.swift:1:8: error: no such module 'Sparkle'\`, but the control build without the mutant did not pass: compile fail" STUB_MODE=unrelated
LANES=2 run_mutants lanes 0 '| M1 | Rename a LauncherPlacement field | caught: compile fail `LauncherPlacement.swift:1:1: error: x`, confirmed by a clean build and a passing control build without the mutant |' STUB_MODE=compile
LANES=2 run_mutants lanes-survived 1 '| M1 | Rename a LauncherPlacement field | SURVIVED: 1 tests passed, none failed |' STUB_MODE=survive
LANES=2 SHARD="1/$(((total + 1) / 2))" run_mutants lanes-share 1 '2 mutant(s) survived, failed to apply or were not tested.' STUB_MODE=survive
rows="$(grep -oE '^\| M[0-9]+ \|' <<<"$mutants_output" | sort)"
[[ "$(wc -l <<<"$rows" | tr -d ' ')" == 2 && "$rows" == "$(sort -u <<<"$rows")" ]] ||
    fail "mutants lanes-share: 2 lanes must print each of the 2 mutants of the shard once, got \"$mutants_output\""
ln -s "$stub/second-rsync-fails" "$stub/rsync"
LANES=2 run_mutants lanes-dead-lane 1 'A lane of scripts/mutants.sh stopped before it tested each of its mutants.' STUB_MODE=compile
rm "$stub/rsync"
ln -s "$stub/no-claim-mkdir" "$stub/mkdir"
LANES=2 run_mutants lanes-no-claim 1 'Only 0 of the 1 mutants of this run were tested' STUB_MODE=compile
rm "$stub/mkdir"
load='The unmutated suite passed alone, then did not pass in a second lane while the lanes ran at once (lane 2: caught: 1 test(s) fail, including `a()`). A test that fails under load makes a mutant look caught, so no result above counts, and each mutant is tested again, one at a time.'
LANES=2 run_mutants lanes-load 0 "$load" STUB_LOAD=1 STUB_MODE=compile
[[ "${mutants_output##*"$load"}" == *'| M1 | Rename a LauncherPlacement field | caught: compile fail'* ]] ||
    fail "mutants lanes-load: M1 must be tested again in one lane after the second lane failed under load, got \"$mutants_output\""
LANES=2 run_mutants lanes-load-survived 1 "$load" STUB_LOAD=1 STUB_MODE=survive
[[ "${mutants_output##*"$load"}" == *'| M1 | Rename a LauncherPlacement field | SURVIVED: 1 tests passed, none failed |'*'1 mutant(s) survived, failed to apply or were not tested.'* ]] ||
    fail "mutants lanes-load-survived: a mutant that survives in the one lane must fail the run, got \"$mutants_output\""
LANES=2 SHARD="1/$(((total + 1) / 2))" run_mutants lanes-load-share 1 "$load" STUB_LOAD=1 STUB_LOAD_FIRST=1 STUB_MODE=survive
rows="$(grep -oE '^\| M[0-9]+ \|' <<<"${mutants_output##*"$load"}" | sort -u)"
[[ "$(wc -l <<<"$rows" | tr -d ' ')" == 2 && "$mutants_output" == *'2 mutant(s) survived, failed to apply or were not tested.'* ]] ||
    fail "mutants lanes-load-share: a lane that has mutants left when lane 2 fails under load must stop without an error, and both mutants of the shard must be tested again in one lane, got \"$mutants_output\""
LANES=0 run_mutants lanes-zero 64 'Usage: bash scripts/mutants.sh [--shard <n>/<total>] [--lanes <count>]'
run_mutants signal 1 '| M1 | Rename a LauncherPlacement field | NOT TESTED: the run ended with exit status 143, from a signal' STUB_MODE=signal STUB_LOG="$scratch/tests.log"
mkdir -p "$root/.build/mutants"
cp "$scratch/tests.log" "$root/.build/mutants/M1.log"
chmod a-w "$root/.build/mutants/M1.log"
run_mutants stale-log 1 '| M1 | Rename a LauncherPlacement field | NOT TESTED: no Swift Testing run finished, so the run proves nothing. The first error is `error: link command failed'
rm -rf "$root/.build/mutants"
mkdir -p "$root/.build/mutants/baseline.log"
run_mutants unopenable-log 1 'NOT TESTED: .build/mutants/baseline.log could not be opened fresh, so the run did not start'

((fails == 0)) || exit 1
