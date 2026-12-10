#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-scope.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
repo="$scratch/repo"
failures=0
mkdir "$repo"
git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' file; do
    if [[ -e "$file" || -L "$file" ]]; then printf '%s\0' "$file"; fi
done | tar -cf - --null -T - | tar -xf - -C "$repo"
repo_git() { git -C "$repo" -c user.name=check -c user.email=check@example.invalid -c commit.gpgsign=false "$@"; }
repo_git init -q -b main
repo_git add -A
repo_git commit -q -m base
repo_git tag base
repo_git update-ref refs/remotes/origin/main HEAD

fail() {
    printf 'check-scope: %s\n' "$1" >&2
    failures=$((failures + 1))
}
# WARNING: the checks run in the copy with CI unset, so each case sets CI itself.
plan() {
    (cd "$repo" && env -u CI "$@" </dev/null)
}
diff_of() {
    repo_git reset -q --hard base
    for file in "$@"; do printf '\n' >>"$repo/$file"; done
    repo_git commit -q -a -m change
}

full="$(plan bash scripts/check-fast.sh --full --dry-run)"
full_tests="$(plan bash scripts/check-fast.sh --full --tests --dry-run)"
for test in scripts/lint/tests/*.sh scripts/check-scope.sh scripts/check-pre-push.sh; do
    grep -qxF "$test" <<<"$full_tests" || fail "--full does not run $test. Add it to the tests of scripts/check-fast.sh."
done
for name in knip check-types lint-wrappers check-docs; do
    grep -qxF "$name" <<<"$full" || fail "--full does not run $name."
done
[[ "$full" == *"$full_tests" ]] || fail "--full runs other tests than --full --tests."

for change in docs/releasing.md Sources/Ciel/App/AboutController.swift scripts/lint/claims.txt; do
    diff_of "$change"
    [[ "$(plan env CI=true bash scripts/check-fast.sh --dry-run)" == "$full" ]] || fail "with CI set and a diff of $change, check-fast does not run every check. CI must run every check."
    [[ "$(plan env CI=true bun run --silent test:changed --dry-run)" == "$full_tests" ]] || fail "with CI set and a diff of $change, bun run test:changed does not run every test. CI must run every test."
    [[ "$(plan bun run --silent test --dry-run)" == "$full_tests" ]] || fail "bun run test does not run every test."
done

diff_of docs/releasing.md
docs="$(plan bash scripts/check-fast.sh --dry-run)"
grep -qxF check-docs <<<"$docs" || fail "a docs-only diff does not run check-docs."
! grep -qxF -e knip -e check-types -e lint-wrappers <<<"$docs" || fail "a docs-only diff runs a check of code: $(tr '\n' ' ' <<<"$docs")"
! grep -q / <<<"$docs" || fail "a docs-only diff runs a test: $(grep / <<<"$docs" | tr '\n' ' ')"

diff_of Sources/Ciel/App/AboutController.swift
swift="$(plan bash scripts/check-fast.sh --dry-run)"
for name in knip check-types lint-wrappers check-docs; do
    grep -qxF "$name" <<<"$swift" || fail "a code diff does not run $name. A code diff must run every static check."
done
# WARNING: this test names the Swift file, so it is the one test that the diff runs.
[[ "$(grep / <<<"$swift")" == scripts/check-scope.sh ]] || fail "a diff of a Swift file that only this test names runs other tests: $(grep / <<<"$swift" | tr '\n' ' ')"

diff_of scripts/lint/claims.txt
claims="$(plan bash scripts/check-fast.sh --tests --dry-run)"
grep -qxF scripts/lint/tests/check-lint-claims.sh <<<"$claims" || fail "a diff of claims.txt does not run check-lint-claims.sh, whose lint names claims.txt."
! grep -qxF scripts/lint/tests/check-lint-docs.sh <<<"$claims" || fail "a diff of claims.txt runs check-lint-docs.sh, which names no file that names claims.txt."

printf 'new\n' >"$repo/scripts/lint/tests/check-lint-new.sh"
grep -qxF scripts/lint/tests/check-lint-new.sh <<<"$(plan bash scripts/check-fast.sh --tests --dry-run)" || fail "an untracked new test does not run."
rm "$repo/scripts/lint/tests/check-lint-new.sh"

diff_of scripts/check-fast.sh
[[ "$(plan bash scripts/check-fast.sh --dry-run)" == "$full" ]] || fail "a diff of check-fast.sh does not run every check."
repo_git update-ref -d refs/remotes/origin/main
[[ "$(plan bash scripts/check-fast.sh --dry-run 2>/dev/null)" == "$full" ]] || fail "with no origin/main, check-fast does not run every check."

if [[ $failures -gt 0 ]]; then
    printf 'check-scope: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-scope: every case gave the expected result."
