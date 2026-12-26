#!/bin/bash
# WARNING: a release goes out with the full archive when a delta is missing, so a failure here prints a line and exits 0.
set -euo pipefail
if [[ $# -ne 3 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || -z "$2" ]]; then
    printf 'Usage: bash scripts/release/previous-releases.sh <version> <folder> <Info.plist>\nDownloads the zips of the 3 newest releases other than <version> to <folder>, for scripts/release/deltas.sh. Keeps a zip only when its signature in the appcast of its release matches SUPublicEDKey, and writes that signature to <zip>.edSignature.\n' >&2
    exit 64
fi
version="$1" folder="$2" public_key="$(plutil -extract SUPublicEDKey raw "$3")" repo="${GITHUB_REPOSITORY:-mauriciopolvora/ciel}"
mkdir -p "$folder"
rm -f "${folder:?}"/Ciel-*-arm64.zip "${folder:?}"/Ciel-*-arm64.zip.edSignature
work="$(mktemp -d "$folder/.previous.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
if ! tags="$(gh api "repos/$repo/releases?per_page=100" --jq '.[] | select((.draft or .prerelease) | not) | .tag_name')"; then
    printf 'Could not list the releases of %s, so this release has no deltas.\n' "$repo"; exit 0
fi
# WARNING: the API sorts by commit date, so the newest versions need their own sort.
versions="$(sed -n 's/^v\([0-9]*\.[0-9]*\.[0-9]*\)$/\1/p' <<<"$tags" | { grep -vxF "$version" || true; } |
    sort -t. -k1,1nr -k2,2nr -k3,3nr | sed -n 1,3p)"
skip() { printf 'No delta from %s: %s. Its copies get the full archive.\n' "$previous" "$1"; }
download() { gh release download "v$previous" --repo "$repo" --pattern "$1" --output "$work/$previous-$1"; }
for previous in $versions; do
    zip="Ciel-$previous-arm64.zip"
    if ! download appcast.xml; then skip 'could not download its appcast.xml'; continue; fi
    signature="$(xmllint --nonet --xpath "string(//item/enclosure/@*[name()='sparkle:edSignature'])" "$work/$previous-appcast.xml")" ||
        signature=''
    if [[ ! "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]]; then skip 'its appcast.xml has no signature of the zip'; continue; fi
    if ! download "$zip"; then skip "could not download $zip"; continue; fi
    # WARNING: anyone who can edit a release can replace its zip and give the app an ad hoc signature, so only the update key counts.
    if ! swift "$(dirname "$0")/VerifyUpdate.swift" "$public_key" "$signature" "$work/$previous-$zip"; then
        skip "$zip does not match its signature in appcast.xml and SUPublicEDKey"; continue
    fi
    printf '%s\n' "$signature" >"$folder/$zip.edSignature"
    mv "$work/$previous-$zip" "$folder/$zip"
    printf 'Downloaded %s, %s bytes. Its signature is valid.\n' "$zip" "$(wc -c <"$folder/$zip" | tr -d ' ')"
done
