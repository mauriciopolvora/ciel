#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-release-notes.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0
install='Signed with Developer ID and notarized by Apple. Requires an Apple Silicon Mac. Download Ciel.dmg, open it, and drag Ciel to Applications.'

expect() {
    local want="$1" name="$2" text="$3" list="$4" root output status=0
    shift 4
    case_number=$((case_number + 1))
    root="$scratch/$case_number"
    mkdir -p "$root/scripts/release" "$root/Resources/WhatsNew"
    cp scripts/release/release-notes.mjs "$root/scripts/release/"
    printf '%s\n' "$list" >"$root/Resources/WhatsNew/whats-new.json"
    output="$(node "$root/scripts/release/release-notes.mjs" "$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" ]] || { [[ "$want" -eq 1 && "$output" != "$text"* ]]; } ||
        { [[ "$want" -ne 1 && "$output" != "$text" ]]; }; then
        printf 'FAIL %s: exit %s, expected %s with:\n%s\nOutput:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

two='[{"version":"0.7.0","features":[{"title":"Old","detail":"Gone."}]},{"version":"0.8.0","features":[{"title":"File search","detail":"Files show below apps.","video":{"file":"file-search.mp4","label":"Files show."}},{"title":"New Settings","detail":"A sidebar."}]}]'
expect 0 "the entry of the version" "## What's new

- **File search.** Files show below apps.
- **New Settings.** A sidebar.

$install" "$two" 0.8.0
expect 0 "a version with no entry" "$install" "$two" 0.8.1
expect 0 "an empty list" "$install" "[]" 0.8.0
expect 64 "no version" "Usage: release-notes.mjs <version x.y.z>"$'\n'"Prints the GitHub release notes: the features of the Resources/WhatsNew/whats-new.json entry for the version, then how to install." "$two"
expect 64 "a tag instead of a version" "Usage: release-notes.mjs <version x.y.z>"$'\n'"Prints the GitHub release notes: the features of the Resources/WhatsNew/whats-new.json entry for the version, then how to install." "$two" v0.8.0
marks='[{"version":"0.8.0","features":[{"title":"Bold **title**","detail":"Line one\nline *two* with `code`, [a link](x), <b>, a_b, ~old~ & a\\path | pipe."}]}]'
escaped='- **Bold \*\*title\*\*.** Line one line \*two\* with \`code\`, \[a link\](x), \<b\>, a\_b, \~old\~ \& a\\path \| pipe.'
expect 0 "Markdown punctuation and a newline" "## What's new

$escaped

$install" "$marks" 0.8.0
expect 1 "an object instead of a list" "release-notes: Resources/WhatsNew/whats-new.json is not a list of entries" "{}" 0.8.0
expect 1 "a feature with no detail" "release-notes: Resources/WhatsNew/whats-new.json is not a list of entries" '[{"version":"0.8.0","features":[{"title":"File search"}]}]' 0.8.1
expect 1 "an entry with no features" "release-notes: Resources/WhatsNew/whats-new.json is not a list of entries" '[{"version":"0.8.0"}]' 0.8.0
expect 1 "an entry with an empty feature list" "release-notes: Resources/WhatsNew/whats-new.json is not a list of entries" '[{"version":"0.8.0","features":[]}]' 0.8.0
expect 1 "another entry with an empty feature list" "release-notes: Resources/WhatsNew/whats-new.json is not a list of entries" '[{"version":"0.7.0","features":[]},{"version":"0.8.0","features":[{"title":"T","detail":"D."}]}]' 0.8.0
expect 1 "a list that is not JSON" "release-notes: cannot read Resources/WhatsNew/whats-new.json: " "[{" 0.8.0

if [[ "$failures" -gt 0 ]]; then
    printf 'check-release-notes: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-release-notes: ok"
