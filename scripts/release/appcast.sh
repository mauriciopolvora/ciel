#!/bin/bash
set -euo pipefail
if [[ $# -lt 4 ]]; then
    printf 'Usage: bash scripts/release/appcast.sh <Info.plist> <archive.zip> <key file> <appcast.xml> [<delta>...]\n' >&2; exit 1
fi
plist="$1" archive="$2" key_file="$3" appcast="$4"
shift 4
sign_update="$(dirname "$0")/../../.build/artifacts/sparkle/Sparkle/bin/sign_update"
version="$(plutil -extract CFBundleVersion raw "$plist")"
short_version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
minimum_system="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
sign() {
    # WARNING: on a malformed key sign_update prints the key, so tracing stays off until the signature is well formed.
    local tracing="${-//[^x]/}"
    { set +x; } 2>/dev/null
    signature="$(sed -n 's/^SPARKLE_PRIVATE_ED_KEY=//p' "$key_file" | "$sign_update" -p --ed-key-file - "$1" 2>/dev/null)" ||
        signature=''
    [[ "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]] || signature=''
    if [[ -n "$tracing" ]]; then set -x; fi
    if [[ -z "$signature" ]]; then
        printf 'sign_update could not sign %s with the key in %s.\n' "$1" "$key_file" >&2; exit 1
    fi
    if ! swift "$(dirname "$0")/VerifyUpdate.swift" "$(plutil -extract SUPublicEDKey raw "$plist")" "$signature" "$1"; then
        printf 'The key in %s does not match SUPublicEDKey in %s, so installed copies would reject this update.\n' \
            "$key_file" "$plist" >&2; exit 1
    fi
}
deltas=''
for delta in "$@"; do
    name="$(basename "$delta")"
    if [[ ! "$name" =~ ^Ciel-"$short_version"-from-([0-9]+)\.delta$ ]]; then
        printf '%s is not named Ciel-%s-from-<build>.delta. Make it with scripts/release/deltas.sh.\n' "$delta" "$short_version" >&2; exit 1
    fi
    from="${BASH_REMATCH[1]}"
    sign "$delta"
    deltas+="
                <enclosure url=\"https://github.com/mauriciopolvora/ciel/releases/download/v$short_version/$name\" sparkle:deltaFrom=\"$from\" length=\"$(wc -c <"$delta" | tr -d ' ')\" type=\"application/octet-stream\" sparkle:edSignature=\"$signature\"/>"
done
if [[ -n "$deltas" ]]; then
    deltas="
            <sparkle:deltas>$deltas
            </sparkle:deltas>"
fi
sign "$archive"
cat >"$appcast" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>Ciel</title>
        <item>
            <title>Ciel $short_version</title>
            <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
            <sparkle:version>$version</sparkle:version>
            <sparkle:shortVersionString>$short_version</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>$minimum_system</sparkle:minimumSystemVersion>
            <enclosure url="https://github.com/mauriciopolvora/ciel/releases/download/v$short_version/$(basename "$archive")" length="$(wc -c <"$archive" | tr -d ' ')" type="application/octet-stream" sparkle:edSignature="$signature"/>$deltas
        </item>
    </channel>
</rss>
EOF
