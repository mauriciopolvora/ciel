#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-whats-new-version.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0

expect() {
    local want="$1" name="$2" text="$3" versions="$4" root output status=0 entries=() version
    shift 4
    case_number=$((case_number + 1))
    root="$scratch/$case_number"
    mkdir -p "$root/scripts/release" "$root/Resources/WhatsNew"
    cp scripts/release/whats-new-version.mjs "$root/scripts/release/"
    for version in $versions; do
        entries+=("{\"version\":\"$version\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"v.mp4\",\"label\":\"L\"}}]}")
    done
    printf '[%s]\n' "$(IFS=,; echo "${entries[*]}")" >"$root/Resources/WhatsNew/whats-new.json"
    output="$(node "$root/scripts/release/whats-new-version.mjs" "$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "the entry of the version being released" "" "0.8.0" 0.7.0 0.8.0
expect 0 "entries of released versions" "" "0.6.0 0.7.0" 0.7.0 0.7.1
expect 0 "no entries" "" "" 0.7.0 0.8.0
expect 1 "an entry for a version that this release skips" "has an entry for 0.8.0, newer than the latest release 0.7.0, but this release is 0.7.1" "0.8.0" 0.7.0 0.7.1
expect 1 "an entry beyond the version being released" "has an entry for 0.9.0" "0.8.0 0.9.0" 0.7.0 0.8.0
expect 1 "a newer patch" "has an entry for 0.7.2" "0.7.2" 0.7.1 0.8.0
expect 0 "a two digit part" "" "0.10.0" 0.10.0 0.10.1
expect 1 "a two digit part that is newer" "has an entry for 0.10.0" "0.10.0" 0.9.0 0.9.1
expect 64 "no arguments" "Usage: whats-new-version.mjs" "0.8.0"
expect 64 "a tag instead of a version" "Usage: whats-new-version.mjs" "0.8.0" v0.7.0 0.8.0
expect 0 "the version being released equals an entry newer than latest by a major" "" "1.0.0" 0.9.0 1.0.0

if [[ "$failures" -gt 0 ]]; then
    printf 'check-whats-new-version: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-whats-new-version: ok"
