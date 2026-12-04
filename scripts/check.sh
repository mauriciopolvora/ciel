#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unit_only=0
fast=1
for arg in "$@"; do
    case "$arg" in
    --unit-only) unit_only=1 ;;
    --no-fast) fast=0 ;;
    *) printf 'Usage: bash scripts/check.sh [--unit-only] [--no-fast]\n--no-fast skips scripts/check-fast.sh, which the check-fast job of checks.yml runs on Linux.\n' >&2; exit 1 ;;
    esac
done
[[ $fast -eq 0 ]] || bash scripts/check-fast.sh
# WARNING: check-fast runs the SwiftSyntax lint on Linux, so it runs here too, to prove that it builds and passes with the Swift of Xcode.
[[ $fast -eq 1 ]] || bash scripts/lint/tests/check-lint-wrappers.sh
plutil -lint Resources/Info.plist Resources/Ciel.entitlements
if [[ "$(plutil -extract SUFeedURL raw Resources/Info.plist)" != https://* ]] ||
    ! plutil -extract SUPublicEDKey raw Resources/Info.plist | grep -qE '^[A-Za-z0-9+/]{43}=$'; then
    printf 'Info.plist needs an https SUFeedURL and a base64 Ed25519 SUPublicEDKey for updates. Set both in Resources/Info.plist.\n' >&2; exit 1
fi
if [[ -n "${CI:-}" && ! -f "${CIEL_MEANING_MODEL:-}" ]]; then
    printf 'CI runs the meaning reference test, so set CIEL_MEANING_MODEL to the pinned embeddinggemma-2-Q8_0.gguf that checks.yml downloads.\n' >&2; exit 1
fi
swift format lint --strict --recursive Sources Tests scripts/GenerateIcon.swift scripts/release/GenerateDMGBackground.swift scripts/release/VerifyUpdate.swift scripts/lint/wrappers Package.swift
bash scripts/test.sh -c release -Xswiftc -warnings-as-errors
bash scripts/benchmark.sh
bash scripts/release/check-appcast.sh
if [[ $unit_only -eq 1 ]]; then exit 0; fi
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
if [[ -n "${CIEL_SPEECH_MODEL:-}" ]]; then
    speech_status=0
    speech_output="$("$check_binary" --speech-quit-test 2>&1)" || speech_status=$?
    printf '%s\n' "$speech_output"
    if [[ $speech_status -ne 0 ]]; then
        if grep -q '^PASS speech model loaded and ran one transcription$' <<<"$speech_output"; then
            printf 'Quitting with the speech model loaded exited %d instead of 0. applicationShouldTerminate must wait for TranscribeCppTranscriber.close() before the app exits.\n' "$speech_status" >&2
        else
            printf 'The speech quit test exited %d, and its output has no PASS line for the transcription. Read the output above. When it stopped before the transcription, set CIEL_SPEECH_MODEL to the pinned model file. When it crashed on quit, applicationShouldTerminate must wait for TranscribeCppTranscriber.close() before the app exits.\n' "$speech_status" >&2
        fi
        exit 1
    fi
    if ! grep -q '^PASS speech model loaded and ran one transcription$' <<<"$speech_output"; then
        printf 'The speech quit test exited 0 before it loaded the model and ran a transcription. Set CIEL_SPEECH_MODEL to the pinned model file, and read the output above for the step that did not run.\n' >&2
        exit 1
    fi
    printf 'PASS quitting with the speech model loaded exits 0\n'
else
    printf 'Skipped the speech quit test: set CIEL_SPEECH_MODEL to a speech model file to run it.\n' >&2
fi
window_status=0
"$check_binary" --window-test || window_status=$?
if [[ $window_status -eq 2 && -z "${CI:-}" ]]; then
    printf 'Skipped the window test: grant Accessibility access to the app that runs this script, such as your terminal. CI fails on this skip.\n' >&2
elif [[ $window_status -ne 0 ]]; then
    exit "$window_status"
fi
