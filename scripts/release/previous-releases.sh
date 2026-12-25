#!/bin/bash
# WARNING: a release goes out with the full archive when a delta is missing, so a failure here prints a line and exits 0.
set -euo pipefail
if [[ $# -ne 2 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || -z "$2" ]]; then
    printf 'Usage: bash scripts/release/previous-releases.sh <version> <folder>\nDownloads the zips of the 3 newest releases other than <version> to <folder>, for scripts/release/deltas.sh.\n' >&2
    exit 64
fi
version="$1" folder="$2" repo="${GITHUB_REPOSITORY:-mauriciopolvora/ciel}"
mkdir -p "$folder"
rm -f "${folder:?}"/Ciel-*-arm64.zip "${folder:?}"/Ciel-*-arm64.zip.part
# WARNING: the releases before 0.6.0 have no appcast and no updater, so no copy of them can apply a delta.
if ! tags="$(gh api "repos/$repo/releases?per_page=100" --jq \
    '.[] | select((.draft or .prerelease) | not) | select([.assets[].name] | index("appcast.xml") != null) | .tag_name')"; then
    printf 'Could not list the releases of %s, so this release has no deltas.\n' "$repo"; exit 0
fi
# WARNING: the API sorts by commit date, so the newest versions need their own sort.
versions="$(sed -n 's/^v\([0-9]*\.[0-9]*\.[0-9]*\)$/\1/p' <<<"$tags" | { grep -vxF "$version" || true; } |
    sort -t. -k1,1nr -k2,2nr -k3,3nr | sed -n 1,3p)"
for previous in $versions; do
    zip="Ciel-$previous-arm64.zip"
    if gh release download "v$previous" --repo "$repo" --pattern "$zip" --output "$folder/$zip.part" &&
        mv "$folder/$zip.part" "$folder/$zip"; then
        printf 'Downloaded %s, %s bytes.\n' "$zip" "$(wc -c <"$folder/$zip" | tr -d ' ')"
    else
        rm -f "${folder:?}/${zip:?}.part"
        printf 'No delta from %s: could not download %s. Its copies get the full archive.\n' "$previous" "$zip"
    fi
done
