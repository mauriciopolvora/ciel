#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

# WARNING: a hook sets GIT_DIR and other git variables, which would point the scratch repo at the real one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-folders.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0

expect() {
    local want="$1" name="$2" text="$3" root output status=0
    case_number=$((case_number + 1))
    root="$scratch/$case_number"
    mkdir -p "$root/scripts/lint"
    cp scripts/lint/check-folders.mjs "$root/scripts/lint/"
    printf '{"limit": 40, "exceptions": {}}\n' >"$root/scripts/lint/folders.json"
    git -C "$root" init -q
    git -C "$root" config core.excludesFile /dev/null
    (cd "$root" && eval "$4") ||
        { printf 'check-lint-folders: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    output="$(node "$root/scripts/lint/check-folders.mjs" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

files() {
    mkdir -p "$1"
    for ((index = 1; index <= $2; index++)); do
        printf x >"$1/$index.txt"
    done
}

expect 0 "a folder with 40 files" "" 'files src 40'
expect 1 "a folder with 41 files and no exception" "src/ has 41 files, more than the limit of 40" 'files src 41'
expect 0 "a folder with 41 files and an exception" "" 'files src 41 && printf "{\"limit\": 40, \"exceptions\": {\"src/\": {\"why\": \"a tool reads it flat\"}}}\n" >scripts/lint/folders.json'
expect 1 "an exception for a folder at the limit" "src/ has 40 files, the limit of 40 or fewer. Remove its exception" 'files src 40 && printf "{\"limit\": 40, \"exceptions\": {\"src/\": {\"why\": \"a tool reads it flat\"}}}\n" >scripts/lint/folders.json'
expect 1 "an exception with no why" "the exception for src/ needs a why" 'files src 41 && printf "{\"limit\": 40, \"exceptions\": {\"src/\": {}}}\n" >scripts/lint/folders.json'
expect 1 "no config" "scripts/lint/folders.json is missing" 'rm scripts/lint/folders.json'

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-folders: %s cases failed\n' "$failures" >&2
    exit 1
fi
