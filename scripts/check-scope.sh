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
# WARNING: the cases change files that only this guard adds, so a rename of a file of the app does not break them.
probe=Sources/Ciel/ScopeProbe.swift
printf 'let scopeProbe = 1\n' >"$repo/$probe"
agent_scripts=.agents/skills/verify-ciel/scripts
lint_tests="scripts/lint/tests"
printf 'bash "$(dirname "$0")/scope-inner.sh"\n' >"$repo/$agent_scripts/scope-outer.sh"
printf 'exit 0\n' >"$repo/$agent_scripts/scope-inner.sh"
printf 'find .agents -name scope-outer.sh -exec bash {} \\;\n' >"$repo/$lint_tests/check-lint-scope.sh"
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
# WARNING: the list of tests comes from the names of the files and not from check-fast.sh, so a test that check-fast.sh stops running fails here. check.sh runs check-appcast.sh on macOS.
# WARNING: a glob pathspec stops * at a /, as the globs of check-fast.sh do, so a helper in a folder under scripts/lint/tests is not a test.
while IFS= read -r -d '' test; do
    case "$test" in scripts/check-fast.sh | scripts/release/check-appcast.sh) continue ;; esac
    grep -qxF "$test" <<<"$full_tests" || fail "--full does not run $test. Add it to the tests of scripts/check-fast.sh."
done < <(git ls-files -z -- ':(glob)scripts/check-*.sh' ':(glob)scripts/release/check-*.sh' ':(glob)scripts/lint/tests/*.sh' ':(glob).agents/skills/*/scripts/check-*.sh')
for name in knip "bun lint" "bun fmt" check-types lint-wrappers check-docs; do
    grep -qxF "$name" <<<"$full" || fail "--full does not run $name."
done
[[ "$full" == *"$full_tests" ]] || fail "--full runs other tests than --full --tests."

for change in docs/releasing.md "$probe" scripts/lint/claims.txt; do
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

diff_of "$probe"
swift="$(plan bash scripts/check-fast.sh --dry-run)"
for name in knip "bun lint" "bun fmt" check-types lint-wrappers check-docs; do
    grep -qxF "$name" <<<"$swift" || fail "a code diff does not run $name. A code diff must run every static check."
done
[[ "$(grep / <<<"$swift")" == scripts/check-scope.sh ]] || fail "a diff of a Swift file that only this test names runs other tests: $(grep / <<<"$swift" | tr '\n' ' ')"

diff_of "$agent_scripts/scope-inner.sh"
grep -qxF "$lint_tests/check-lint-scope.sh" <<<"$(plan bash scripts/check-fast.sh --tests --dry-run)" || fail "a diff of a script that a script in $agent_scripts runs does not run the test that names that script."

repo_git reset -q --hard base
odd="Sources/Ciel/odd"$'\n'"scripts/check-build-number.sh"$'\n'"z.swift"
mkdir -p "$repo/${odd%/*}" && printf 'let a = 1\n' >"$repo/$odd"
! grep -qxF scripts/check-build-number.sh <<<"$(plan bash scripts/check-fast.sh --tests --dry-run)" || fail "a file name with a newline selects a test whose path is a part of the name."
rm -rf "$repo/Sources/Ciel/odd"$'\n'"scripts"

diff_of scripts/lint/claims.txt
claims="$(plan bash scripts/check-fast.sh --tests --dry-run)"
grep -qxF scripts/lint/tests/check-lint-claims.sh <<<"$claims" || fail "a diff of claims.txt does not run check-lint-claims.sh, whose lint names claims.txt."
! grep -qxF scripts/lint/tests/check-lint-docs.sh <<<"$claims" || fail "a diff of claims.txt runs check-lint-docs.sh, which names no file that names claims.txt."

diff_of scripts/lint/wrappers/Sources/WrapperLint/WrapperLint.swift
grep -qxF scripts/lint/tests/check-lint-wrappers.sh <<<"$(plan bash scripts/check-fast.sh --tests --dry-run)" || fail "a diff of the Swift source of the wrapper lint does not run check-lint-wrappers.sh, which names its folder."

repo_git reset -q --hard base
new_test="scripts/lint/tests/$(printf check-lint-%s.sh "$RANDOM")"
printf 'new\n' >"$repo/$new_test"
grep -qxF "$new_test" <<<"$(plan bash scripts/check-fast.sh --tests --dry-run)" || fail "an untracked new test does not run."
rm "$repo/$new_test"

for name in $'Sources/Ciel/A\tB".swift' -A.swift; do
    printf 'let a = 1\n' >"$repo/$name"
    odd="$(plan bash scripts/check-fast.sh --dry-run 2>&1)" || fail "an untracked file named $(printf %q "$name") stops check-fast: $odd"
    grep -qxF knip <<<"$odd" || fail "an untracked Swift file named $(printf %q "$name") does not run the checks of code."
    rm "$repo/$name"
done

for change in scripts/check-fast.sh scripts/changed-files.sh package.json bun.lock site/bun.lock; do
    diff_of "$change"
    [[ "$(plan bash scripts/check-fast.sh --dry-run)" == "$full" ]] || fail "a diff of $change does not run every check. It can change the result of any check."
done

# WARNING: a real run with CI set takes minutes, so this copy replaces each step except the shell syntax lint with one that passes, then checks that the result of that lint gets to the exit status.
repo_git reset -q --hard base
stubs="$scratch/bin"
mkdir -p "$stubs" "$repo/node_modules/.bin"
for tool in bun node "$repo/node_modules/.bin/knip"; do
    [[ $tool == */* ]] || tool="$stubs/$tool"
    printf '#!/bin/sh\nexit 0\n' >"$tool" && chmod +x "$tool"
done
for step in "$repo"/scripts/lint/*.sh "$repo"/scripts/*.sh "$repo"/scripts/release/check-*.sh "$repo"/.agents/skills/*/scripts/check-*.sh "$repo"/scripts/lint/tests/*.sh; do
    [[ $step == */scripts/lint/check-syntax.sh || $step == */scripts/check-fast.sh ]] || printf 'exit 0\n' >"$step"
done
plan env CI=true PATH="$stubs:$PATH" bash scripts/check-fast.sh >"$scratch/ci.log" 2>&1 || fail "with CI set and every step but the shell syntax lint replaced, check-fast fails: $(tail -3 "$scratch/ci.log")"
printf 'if then\n' >"$repo/scripts/broken.sh"
if plan env CI=true PATH="$stubs:$PATH" bash scripts/check-fast.sh >"$scratch/ci.log" 2>&1; then
    fail "with CI set, a shell syntax error in a script does not fail check-fast."
else
    grep -qxF 'check-fast: failed: shell syntax' "$scratch/ci.log" || fail "with CI set, a shell syntax error fails check-fast with: $(tail -1 "$scratch/ci.log")"
fi
repo_git reset -q --hard base
repo_git clean -q -f -d -x

diff_of docs/releasing.md
repo_git update-ref -d refs/remotes/origin/main
[[ "$(plan bash scripts/check-fast.sh --dry-run 2>/dev/null)" == "$full" ]] || fail "with no origin/main, check-fast does not run every check."

if [[ $failures -gt 0 ]]; then
    printf 'check-scope: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-scope: every case gave the expected result."
