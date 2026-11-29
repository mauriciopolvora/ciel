#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-fetch.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
printf 'pinned\n' >"$scratch/source"
good="$(shasum -a 256 "$scratch/source" | cut -d ' ' -f 1)"
other="$(printf 'other\n' | shasum -a 256 | cut -d ' ' -f 1)"
file_url() {
    local LC_ALL=C path="$1" out="" c i
    for ((i = 0; i < ${#path}; i++)); do
        c="${path:i:1}"
        case "$c" in
            [A-Za-z0-9/._~-]) out+="$c" ;;
            *) out+="$(printf '%%%02X' "'$c")" ;;
        esac
    done
    printf 'file://%s' "$out"
}
url="$(file_url "$scratch/source")"
missing="$(file_url "$scratch/missing")"

expect() {
    local want="$1" name="$2" text="$3" output status=0
    shift 3
    output="$(bash scripts/fetch.sh "$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}
content() {
    if [[ "$(cat "$2" 2>/dev/null)" != "$3" ]]; then
        printf 'FAIL %s: %s holds "%s", expected "%s"\n' "$1" "$2" "$(cat "$2" 2>/dev/null)" "$3"
        failures=$((failures + 1))
    fi
}

expect 0 "a download with the pinned sha256" "" "$url" "$good" "$scratch/a/file"
content "a download with the pinned sha256" "$scratch/a/file" pinned
expect 1 "a download with another sha256" "pin the sha256 that the project publishes" "$url" "$other" "$scratch/b/file"
if [[ -e "$scratch/b/file" || -n "$(ls "$scratch/b")" ]]; then
    printf 'FAIL a download with another sha256 left a file in %s\n' "$scratch/b"
    failures=$((failures + 1))
fi
mkdir -p "$scratch/c"
printf 'pinned\n' >"$scratch/c/file"
expect 0 "a kept file with the pinned sha256" "" "$missing" "$good" "$scratch/c/file"
printf 'stale\n' >"$scratch/c/file"
expect 0 "a kept file with another sha256" "" "$url" "$good" "$scratch/c/file"
content "a kept file with another sha256" "$scratch/c/file" pinned
expect 1 "a url with no file" "Check that the version and the url" "$missing" "$good" "$scratch/d/file"
expect 64 "a short sha256" "Usage:" "$url" abc "$scratch/e/file"
mkdir -p "$scratch/f"
expect 64 "a folder as the file" "Usage:" "$url" "$good" "$scratch/f"
mkdir -p "$scratch/g"
expect 0 "a file name with a backslash" "" "$url" "$good" "$scratch/g/back\\slash"
content "a file name with a backslash" "$scratch/g/back\\slash" pinned
mkdir -p "$scratch/h/bin"
printf '#!/bin/bash\nmkdir -p "$CHECK_FETCH_RACE"\nexec %q "$@"\n' "$(command -v curl)" >"$scratch/h/bin/curl"
chmod +x "$scratch/h/bin/curl"
cp "$scratch/source" "$scratch/café source"
expect 0 "a url with a space and a UTF-8 name" "" "$(file_url "$scratch/café source")" "$good" "$scratch/i/file"
content "a url with a space and a UTF-8 name" "$scratch/i/file" pinned
CHECK_FETCH_RACE="$scratch/h/file" PATH="$scratch/h/bin:$PATH" expect 1 "a folder made during the download" "could not move the download" "$url" "$good" "$scratch/h/file"

if [[ "$failures" -gt 0 ]]; then
    printf 'check-fetch: %s cases failed\n' "$failures" >&2
    exit 1
fi
