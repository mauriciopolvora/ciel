#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-fetch.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
export FETCH_RETRIES=0
printf 'pinned\n' >"$scratch/source"
good="$(shasum -a 256 "$scratch/source" | cut -d ' ' -f 1)"
other="$(printf 'other\n' | shasum -a 256 | cut -d ' ' -f 1)"
file_url() {
    printf 'file://'
    printf '%s' "$1" | od -An -v -tx1 | tr -s ' \n' '\n\n' | awk 'NF { printf "%s", ($1 == "2f" ? "/" : "%" $1) }'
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
FETCH_RETRIES=many expect 64 "a retry count that is not a whole number" "FETCH_RETRIES" "$url" "$good" "$scratch/j/file"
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

mkdir -p "$scratch/k/bin"
printf '#!/bin/bash\nprintf "%%s " "$@" >"$CHECK_FETCH_ARGS"\nexec %q "$@"\n' "$(command -v curl)" >"$scratch/k/bin/curl"
chmod +x "$scratch/k/bin/curl"
(
    unset FETCH_RETRIES
    CHECK_FETCH_ARGS="$scratch/k/args" PATH="$scratch/k/bin:$PATH" bash scripts/fetch.sh "$url" "$good" "$scratch/k/file"
) >/dev/null 2>&1 || true
if [[ "$(cat "$scratch/k/args" 2>/dev/null)" != *"--retry 6 --retry-all-errors --retry-delay 10 "* ]]; then
    printf 'FAIL the default retries: curl got "%s", expected --retry 6 --retry-all-errors --retry-delay 10\n' "$(cat "$scratch/k/args" 2>/dev/null)"
    failures=$((failures + 1))
fi
if [[ "$failures" -gt 0 ]]; then
    printf 'check-fetch: %s cases failed\n' "$failures" >&2
    exit 1
fi
