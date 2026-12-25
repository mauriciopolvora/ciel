#!/bin/bash
set -euo pipefail
if [[ $# -ne 3 || -z "$3" ]]; then
    printf 'Usage: bash scripts/release/deltas.sh <new Ciel.app> <folder of previous zips> <output folder>\nWrites Ciel-<version>-from-<previous build>.delta for each previous zip. Skips a delta that it cannot make, and fails on a delta that does not rebuild the new app.\n' >&2
    exit 64
fi
app="$1" previous="$2" output="$3"
binary_delta="$(dirname "$0")/../../.build/artifacts/sparkle/Sparkle/bin/BinaryDelta"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
rm -f "${output:?}"/Ciel-*-from-*.delta
work="$(mktemp -d "$output/.deltas.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
skip() { printf 'No delta from %s: %s. Its copies get the full archive.\n' "$1" "$2"; }
for zip in "$previous"/Ciel-*.zip; do
    if [[ ! -e "$zip" ]]; then printf 'No zip in %s, so this release has no deltas.\n' "$previous"; break; fi
    name="$(basename "$zip" .zip)"
    old="$work/$name/old/Ciel.app" rebuilt="$work/$name/rebuilt/Ciel.app"
    mkdir -p "$work/$name/old" "$work/$name/rebuilt"
    if ! ditto -x -k "$zip" "$work/$name/old" || ! codesign --verify --strict --deep "$old"; then
        skip "$name" 'its zip holds no app with a valid signature'; continue
    fi
    build="$(plutil -extract CFBundleVersion raw "$old/Contents/Info.plist")" || build=''
    if [[ ! "$build" =~ ^[0-9]+$ ]]; then skip "$name" 'its CFBundleVersion is not a whole number'; continue; fi
    delta="$output/Ciel-$version-from-$build.delta"
    # WARNING: the Sparkle in the old app applies the delta, so a newer BinaryDelta must not pick a newer format. Format 4 needs Sparkle 2.7, and each release since 0.6.0 has 2.10.1 or later.
    if ! "$binary_delta" create --version=4 "$old" "$app" "$delta"; then
        rm -f "${delta:?}"
        skip "$name" 'BinaryDelta could not create it'; continue
    fi
    # WARNING: Sparkle gets the full archive when a delta does not apply, but it stops the update when the rebuilt app has a bad signature.
    if ! "$binary_delta" apply "$old" "$rebuilt" "$delta" || ! diff -r "$app" "$rebuilt" ||
        ! codesign --verify --strict --deep "$rebuilt"; then
        printf 'The delta from %s does not rebuild %s. Fix it, or delete %s to release without this delta.\n' "$name" "$app" "$zip" >&2
        exit 1
    fi
    printf 'Delta from %s (build %s): %s bytes.\n' "$name" "$build" "$(wc -c <"$delta" | tr -d ' ')"
done
