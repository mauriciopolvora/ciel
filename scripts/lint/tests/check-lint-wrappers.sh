#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

# WARNING: a hook sets GIT_DIR and other git variables, which would point the scratch repo at the real one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-wrappers.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0

expect() {
    local want="$1" name="$2" root="$3" output status=0
    output="$(cd "$root" && "$lint" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" ]]; then
        printf 'FAIL %s: exit %s, expected %s. Lint output:\n%s\n' "$name" "$status" "$want" "$output"
        failures=$((failures + 1))
    fi
}

tree() {
    local root="$scratch/$1" path="$2" line="$3"
    mkdir -p "$root/Sources/CielCore" "$(dirname "$root/$path")"
    printf 'import Foundation\n' >"$root/Sources/CielCore/Clean.swift"
    printf 'import Foundation\n%s\n' "$line" >"$root/$path"
    git -C "$root" init -q
    git -C "$root" add -A
    printf '%s\n' "$root"
}

status=0
bash scripts/lint/lint-wrappers.sh || status=$?
if [[ "$status" -ne 0 ]]; then
    printf 'FAIL the current tree: exit %s, expected 0\n' "$status"
    exit 1
fi
build="$(git rev-parse --path-format=absolute --git-common-dir)/ciel-lint-wrappers"
# WARNING: the test build passes the same flags as lint-wrappers.sh, so it reuses the swift-syntax build of the lint.
if ! output="$(swift test -c release --disable-testable-imports --quiet --package-path scripts/lint/wrappers --scratch-path "$build" --only-use-versions-from-resolved-file -Xswiftc -no-whole-module-optimization 2>&1)"; then
    printf 'FAIL the Swift tests of scripts/lint/wrappers:\n%s\n' "$output"
    failures=$((failures + 1))
fi
if ! grep -qE 'Test run with [1-9][0-9]* tests? passed' <<<"$output"; then
    printf 'FAIL the Swift tests of scripts/lint/wrappers ran no Swift Testing test. Output:\n%s\n' "$output"
    failures=$((failures + 1))
fi
lint="$build/release/lint-wrappers"

expect 1 "UserDefaults in the app" "$(tree app Sources/Ciel/Other.swift 'let a = UserDefaults.standard')"
expect 0 "UserDefaults in a test" "$(tree test Tests/CielAppTests/Other.swift 'let a = UserDefaults.standard')"
expect 1 "UserDefaults in a file with a tab in its name" "$(tree tab $'Sources/Ciel/A\tB.swift' 'let a = UserDefaults.standard')"
expect 2 "a file with a syntax error" "$(tree syntax Sources/Ciel/Other.swift 'let a = (1')"
not_utf8="$(tree not-utf8 Sources/Ciel/Other.swift 'let a = 1')"
printf 'let a = "\xff"\n' >"$not_utf8/Sources/Ciel/Other.swift"
expect 2 "a file that is not UTF-8" "$not_utf8"
untracked="$(tree untracked Sources/Ciel/Other.swift 'let a = 1')"
printf 'let a = UserDefaults.standard\n' >"$untracked/Sources/Ciel/New.swift"
expect 0 "an untracked file" "$untracked"
deleted="$(tree deleted Sources/Ciel/Other.swift 'let a = UserDefaults.standard')"
rm "$deleted/Sources/Ciel/Other.swift"
expect 0 "a tracked file that is deleted" "$deleted"
empty="$scratch/empty"
mkdir -p "$empty" && git -C "$empty" init -q
expect 2 "a tree with no Swift files" "$empty"

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-wrappers: %s cases failed\n' "$failures" >&2
    exit 1
fi
