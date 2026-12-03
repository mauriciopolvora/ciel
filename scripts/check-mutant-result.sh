#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-mutant-result.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
work=/private/var/folders/9d/T/ciel-mutants.HFYJJy
fails=0

expect() {
    local name="$1" status="$2" want="$3" got code=0
    got="$(bash scripts/mutant-result.sh M5 "$scratch/$name.log")" || code=$?
    if [[ "$code" != "$status" || "$got" != "$want"* ]]; then
        printf 'check-mutant-result: %s: want exit %s and "%s...", got exit %s and "%s"\n' "$name" "$status" "$want" "$code" "$got" >&2
        fails=$((fails + 1))
    fi
}

cat >"$scratch/tests.log" <<'LOG'
Build complete! (5.73s)
✘ Test everyShippedEntryIDStillResolves() recorded an issue at SavedDataTests.swift:12:9: Expectation failed
✘ Test everyShippedEntryIDStillResolves() failed after 0.002 seconds with 1 issue.
✘ Test utilityIDsAreStable() failed after 0.001 seconds with 1 issue.
✘ Test run with 460 tests failed after 5.679 seconds with 2 issues.
LOG
expect tests 0 'caught: 2 test(s) fail, including `everyShippedEntryIDStillResolves()`'

cat >"$scratch/compile.log" <<LOG
$work/Sources/Ciel/Shortcuts/SpotlightShortcuts.swift:7:39: error: incorrect argument label in call (have 'keyCode:modifiers:', expected 'code:modifiers:')
error: fatalError
LOG
expect compile 0 "caught: compile fail \`SpotlightShortcuts.swift:7:39: error: incorrect argument label in call (have 'keyCode:modifiers:', expected 'code:modifiers:')\`"

printf '\033[1m%s/Tests/CielAppTests/App/MotionTests.swift:3:1: error: a/b\033[0m\n' "$work" >"$scratch/colored.log"
expect colored 0 'caught: compile fail `MotionTests.swift:3:1: error: a/b`'

cat >"$scratch/link.log" <<'LOG'
[22/27] Write Objects.LinkFileList
error: link command failed with exit code 1 (use -v to see invocation)
Undefined symbols for architecture arm64:
  "CielApp.PreferencesController.announce.getter : @Swift.MainActor @Sendable (Swift.String) -> ()", referenced from:
      full type metadata for CielApp.OnboardingController in OnboardingController.swift.o
ld: symbol(s) not found for architecture arm64
error: fatalError
LOG
expect link 1 'NOT TESTED: no test failed and no Swift source failed to compile, so the run proves nothing. The first error is `error: link command failed'

cat >"$scratch/dependency.log" <<LOG
$work/.build/checkouts/Sparkle/Sources/Sparkle.swift:1:1: error: cannot find 'x' in scope
error: fatalError
LOG
expect dependency 1 'NOT TESTED:'

cat >"$scratch/crash.log" <<'LOG'
Build complete! (5.73s)
◇ Test run started.
error: Exited with unexpected signal code 11
LOG
expect crash 1 'NOT TESTED:'

((fails == 0)) || exit 1
