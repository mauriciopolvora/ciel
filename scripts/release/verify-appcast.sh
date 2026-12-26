#!/bin/bash
set -euo pipefail
if [[ $# -ne 3 ]]; then
    printf 'Usage: bash scripts/release/verify-appcast.sh <appcast.xml> <Info.plist> <folder>\nFails unless the appcast has one full archive, each file that it lists is in <folder> with the listed length and a signature that matches SUPublicEDKey, and it lists each delta of this version in <folder>.\n' >&2
    exit 64
fi
appcast="$1" plist="$2" folder="$3"
fail() { printf 'verify-appcast: %s Do not publish this appcast.\n' "$1" >&2; exit 1; }
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
public_key="$(plutil -extract SUPublicEDKey raw "$plist")"
xml() { xmllint --xpath "$1" "$appcast"; }
count="$(xml 'count(//enclosure)')" || fail "$appcast is not valid XML."
[[ "$(xml 'count(//item/enclosure)')" == 1 ]] || fail 'the item does not have one full archive.'
[[ "$(xml "count(//item/*[name()='sparkle:deltas']/enclosure)")" == $((count - 1)) ]] || fail 'a delta is outside sparkle:deltas.'
listed=' '
for ((i = 1; i <= count; i++)); do
    attribute() { xml "string((//enclosure)[$i]/@*[name()='$1'])"; }
    url="$(attribute url)"
    file="${url##*/}" want="Ciel-$version-arm64.zip"
    [[ "$(xml "name((//enclosure)[$i]/..)")" == item ]] || want="Ciel-$version-from-$(attribute sparkle:deltaFrom).delta"
    [[ "$url" == "https://github.com/mauriciopolvora/ciel/releases/download/v$version/$want" ]] ||
        fail "the url $url is not the release asset $want."
    [[ -f "$folder/$file" ]] || fail "$file is not in $folder."
    [[ "$(attribute length)" == "$(wc -c <"$folder/$file" | tr -d ' ')" ]] || fail "the length of $file is wrong."
    swift "$(dirname "$0")/VerifyUpdate.swift" "$public_key" "$(attribute sparkle:edSignature)" "$folder/$file" ||
        fail "the signature of $file does not match SUPublicEDKey in $plist."
    listed+="$file "
    printf 'The appcast lists %s with the right length and signature.\n' "$file"
done
for delta in "$folder/Ciel-$version-from-"*.delta; do
    [[ ! -e "$delta" || "$listed" == *" ${delta##*/} "* ]] || fail "${delta##*/} is in $folder, but the appcast does not list it."
done
