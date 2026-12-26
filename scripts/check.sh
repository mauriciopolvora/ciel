#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unit=1
app=1
fast=1
usage='Usage: bash scripts/check.sh [--unit-only | --app-only] [--no-fast]
--unit-only runs the format check, the unit tests, the benchmarks and the appcast check, and builds no app.
--app-only builds the app and runs its native checks, and runs none of the checks of --unit-only.
--no-fast skips scripts/check-fast.sh, which the check-fast job of checks.yml runs on Linux.
'
for arg in "$@"; do
    case "$arg" in
    --unit-only) app=0 ;;
    --app-only) unit=0 ;;
    --no-fast) fast=0 ;;
    *) printf '%s' "$usage" >&2; exit 1 ;;
    esac
done
[[ $unit -eq 1 || $app -eq 1 ]] || { printf '%s' "$usage" >&2; exit 1; }
if [[ -n "${CI:-}" && ! -f "${CIEL_MEANING_MODEL:-}" ]]; then
    printf 'CI runs the meaning reference test and the meaning quit test, so set CIEL_MEANING_MODEL to the pinned embeddinggemma-2-Q8_0.gguf that checks.yml downloads.\n' >&2; exit 1
fi
if [[ $unit -eq 1 ]]; then
    [[ $fast -eq 0 ]] || bash scripts/check-fast.sh
    # WARNING: check-fast runs the SwiftSyntax lint on Linux, so it runs here too, to prove that it builds and passes with the Swift of Xcode.
    [[ $fast -eq 1 ]] || bash scripts/lint/tests/check-lint-wrappers.sh
    plutil -lint Resources/Info.plist Resources/Ciel.entitlements
    if [[ "$(plutil -extract SUFeedURL raw Resources/Info.plist)" != https://* ]] ||
        ! plutil -extract SUPublicEDKey raw Resources/Info.plist | grep -qE '^[A-Za-z0-9+/]{43}=$'; then
        printf 'Info.plist needs an https SUFeedURL and a base64 Ed25519 SUPublicEDKey for updates. Set both in Resources/Info.plist.\n' >&2; exit 1
    fi
    bash scripts/format.sh --check
    bash scripts/test.sh -c release -Xswiftc -warnings-as-errors
    bash scripts/benchmark.sh
    bash scripts/release/check-appcast.sh
fi
[[ $app -eq 1 ]] || exit 0
bash scripts/build.sh
if [[ ! -d dist/Ciel.app/Contents/Frameworks/Sparkle.framework ]]; then
    printf 'The built app has no Sparkle.framework, so it cannot update itself. Keep the step in scripts/build.sh that copies Sparkle.framework into Contents/Frameworks.\n' >&2; exit 1
fi
codesign --verify --strict --deep dist/Ciel.app
check_dir="$(mktemp -d "$PWD/.build/ciel-checks.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
copy_app() {
    ditto dist/Ciel.app "$1"
    /usr/libexec/PlistBuddy -c "Set CFBundleIdentifier $2" "$1/Contents/Info.plist"
    codesign --force --sign - --preserve-metadata=entitlements,flags "$1"
}
check_identifier="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist).checks"
copy_app "$check_dir/CielChecks.app" "$check_identifier"
copy_app "$check_dir/OtherIdentity.app" "$check_identifier.other"
identity_status=0
"$check_dir/OtherIdentity.app/Contents/MacOS/Ciel" --catalog-test 2>/dev/null || identity_status=$?
if [[ $identity_status -ne 64 ]]; then
    printf "A native check ran outside %s and exited %d instead of 64. LaunchMode must refuse each native check flag under any other bundle id: see LaunchModeTests.\n" "$check_identifier" "$identity_status" >&2
    exit 1
fi
check_binary="$check_dir/CielChecks.app/Contents/MacOS/Ciel"
"$check_binary" --ui-test
"$check_binary" --catalog-test
CIEL_SMOKE_OUTPUT="$PWD/.build/smoke" "$check_binary" --smoke-test
CIEL_PERFORMANCE_OUTPUT="$PWD/.build/performance/native-ui.json" "$check_binary" --performance-test
quit_test() {
    local name="$1" variable="$2" ran="$3" closer="$4" status=0 output
    if [[ -z "${!variable:-}" ]]; then
        printf 'Skipped the %s quit test: set %s to a %s model file to run it.\n' "$name" "$variable" "$name" >&2
        return
    fi
    output="$("$check_binary" "--$name-quit-test" 2>&1)" || status=$?
    printf '%s\n' "$output"
    if [[ $status -ne 0 ]]; then
        if grep -qFx "PASS $ran" <<<"$output"; then
            printf 'Quitting with the %s model loaded exited %d instead of 0. applicationShouldTerminate must wait for %s before the app exits.\n' "$name" "$status" "$closer" >&2
        else
            printf 'The %s quit test exited %d, and its output has no line "PASS %s". Read the output above. When it stopped before that step, set %s to the pinned model file. When it crashed on quit, applicationShouldTerminate must wait for %s before the app exits.\n' "$name" "$status" "$ran" "$variable" "$closer" >&2
        fi
        exit 1
    fi
    if ! grep -qFx "PASS $ran" <<<"$output"; then
        printf 'The %s quit test exited 0 with no line "PASS %s". Set %s to the pinned model file, and read the output above for the step that did not run.\n' "$name" "$ran" "$variable" >&2
        exit 1
    fi
    printf 'PASS quitting with the %s model loaded exits 0\n' "$name"
}
quit_test speech CIEL_SPEECH_MODEL 'speech model loaded and ran one transcription' 'TranscribeCppTranscriber.close()'
quit_test meaning CIEL_MEANING_MODEL 'meaning model loaded and read one batch of file names' 'MeaningStore.close()'
window_status=0
"$check_binary" --window-test || window_status=$?
if [[ $window_status -eq 2 && -z "${CI:-}" ]]; then
    printf 'Skipped the window test: grant Accessibility access to the app that runs this script, such as your terminal. CI fails on this skip.\n' >&2
elif [[ $window_status -ne 0 ]]; then
    exit "$window_status"
fi
