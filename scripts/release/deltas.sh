#!/bin/bash
set -euo pipefail
if [[ $# -ne 4 || -z "$4" ]]; then
    printf 'Usage: bash scripts/release/deltas.sh <new Ciel.app> <its zip> <folder of previous zips> <output folder>\nWrites Ciel-<version>-from-<previous build>.delta for each zip that scripts/release/previous-releases.sh accepted. Leaves out a delta that it cannot make, that is not smaller than the zip, or that does not rebuild the new app.\n' >&2
    exit 64
fi
app="$1" archive="$2" previous="$3" output="$4"
binary_delta="$(dirname "$0")/../../.build/artifacts/sparkle/Sparkle/bin/BinaryDelta"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
public_key="$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")"
full="$(wc -c <"$archive" | tr -d ' ')"
rm -f "${output:?}"/Ciel-*-from-*.delta
work="$(mktemp -d "$output/.deltas.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
skip() { printf 'No delta from %s: %s. Its copies get the full archive.\n' "$1" "$2"; }
for zip in "$previous"/Ciel-*.zip; do
    if [[ ! -e "$zip" ]]; then printf 'No zip in %s, so this release has no deltas.\n' "$previous"; break; fi
    name="$(basename "$zip" .zip)"
    from="${name#Ciel-}" from="${from%-*}"
    # WARNING: release.sh runs this while it can read the release secrets, so nothing may open a zip before this check passes.
    signature="$(cat "$zip.edSignature" 2>/dev/null)" || signature=''
    if [[ ! "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]] ||
        ! swift "$(dirname "$0")/VerifyUpdate.swift" "$public_key" "$signature" "$zip"; then
        skip "$from" "$name.zip has no valid signature from scripts/release/previous-releases.sh"; continue
    fi
    old="$work/$name/old/Ciel.app" rebuilt="$work/$name/rebuilt/Ciel.app"
    mkdir -p "$work/$name/old" "$work/$name/rebuilt"
    if ! ditto -x -k "$zip" "$work/$name/old" || ! codesign --verify --strict --deep "$old"; then
        skip "$from" 'its zip holds no app with a valid signature'; continue
    fi
    build="$(plutil -extract CFBundleVersion raw "$old/Contents/Info.plist")" || build=''
    if [[ ! "$build" =~ ^[0-9]+$ ]]; then skip "$from" 'its CFBundleVersion is not a whole number'; continue; fi
    delta="$work/Ciel-$version-from-$build.delta"
    # WARNING: the Sparkle in the old app applies the delta, so a newer BinaryDelta must not pick a newer format. Format 4 needs Sparkle 2.7, and each release since 0.6.0 has 2.10.1 or later.
    if ! "$binary_delta" create --version=4 "$old" "$app" "$delta"; then
        skip "$from" 'BinaryDelta could not create it'; continue
    fi
    # WARNING: Sparkle gets the full archive when a delta does not apply, but it stops the update when the rebuilt app has a bad signature.
    if ! "$binary_delta" apply "$old" "$rebuilt" "$delta" || ! diff -r "$app" "$rebuilt" ||
        ! codesign --verify --strict --deep "$rebuilt"; then
        printf '::warning::'
        skip "$from" "the delta does not rebuild the app of $version"; continue
    fi
    size="$(wc -c <"$delta" | tr -d ' ')"
    if ((size >= full)); then
        skip "$from" "the delta has $size bytes and the full archive has $full"; continue
    fi
    mv "$delta" "$output/"
    printf 'Delta from %s (build %s): %s bytes.\n' "$from" "$build" "$size"
done
