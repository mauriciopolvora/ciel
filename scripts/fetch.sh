#!/bin/bash
set -euo pipefail
retries="${FETCH_RETRIES:-6}"
if [[ $# -ne 3 || ! "$2" =~ ^[0-9a-f]{64}$ || -d "$3" || ! "$retries" =~ ^[0-9]+$ ]]; then
    printf 'Usage: bash scripts/fetch.sh <url> <sha256> <file>\n<file> is a file path, not a folder. Downloads <url> to <file>, unless <file> already has the sha256, and fails unless <file> has it. A failed download is tried FETCH_RETRIES more times (a whole number, 6 by default), 10 seconds apart.\n' >&2
    exit 64
fi
url="$1"
want="$2"
file="$3"
sum() { shasum -a 256 <"$1" | cut -d ' ' -f 1; }

if [[ -f "$file" && "$(sum "$file")" == "$want" ]]; then exit 0; fi
mkdir -p "$(dirname "$file")"
part="$(mktemp "$file.XXXXXX")"
trap 'rm -f "$part"' EXIT
if ! curl -fsSL --retry "$retries" --retry-all-errors --retry-delay 10 -o "$part" "$url"; then
    printf 'fetch.sh: could not download %s. Check that the version and the url in the workflow name a published file.\n' "$url" >&2
    exit 1
fi
got="$(sum "$part")"
if [[ "$got" != "$want" ]]; then
    printf 'fetch.sh: %s has sha256 %s, not the pinned %s. When you change its version or url, pin the sha256 that the project publishes for the new file. When you changed neither, the file changed upstream: find out why before you pin a new sha256.\n' "$url" "$got" "$want" >&2
    exit 1
fi
if [[ -d "$file" ]] || ! mv -f "$part" "$file" || [[ ! -f "$file" || "$(sum "$file")" != "$want" ]]; then
    printf 'fetch.sh: could not move the download to %s. Make sure that no folder or other process uses that path.\n' "$file" >&2
    exit 1
fi
