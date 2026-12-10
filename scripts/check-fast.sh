#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
usage='Usage: check-fast.sh [--tests] [--full] [--dry-run] [--no-comment-lint]
Runs the checks that need no macOS in parallel and lists each one that failed.
Outside CI, it runs only the checks that the diff against the merge base with origin/main needs.
A diff with no code runs the static checks that read docs and workflows. A code diff runs every
static check and the tests that name a changed file or a script that names a changed file.
With CI set, or with --full, it runs every check.
--tests runs only the tests (bun run test, bun run test:changed).
--dry-run lists the checks that it would run, and runs none.
--no-comment-lint skips the Swift comment lint. The pre-push hook passes it, then runs that lint
on each pushed ref tip.
'
tests_only=0
full=0
dry_run=0
comment_lint=1
for arg in "$@"; do
    case "$arg" in
    --tests) tests_only=1 ;;
    --full) full=1 ;;
    --dry-run) dry_run=1 ;;
    --no-comment-lint) comment_lint=0 ;;
    *) printf '%s' "$usage" >&2 && exit 64 ;;
    esac
done
[[ -z "${CI:-}" ]] || full=1

logs="$(mktemp -d)" || exit 1
trap 'rm -rf "$logs"' EXIT
changed=()
if [[ $full -eq 0 ]]; then
    if bash scripts/changed-files.sh >"$logs/changed"; then
        while IFS= read -r -d '' file; do changed+=("$file"); done <"$logs/changed"
    else
        echo "check-fast: runs every check, because of the line above." >&2
        full=1
    fi
fi
code=$full
for file in ${changed[@]+"${changed[@]}"}; do
    case "$file" in
    # WARNING: a change of this file or of a tool version can change the result of any check, and no file names them, so it runs every check.
    scripts/check-fast.sh | scripts/changed-files.sh | package.json | bun.lock | bunfig.toml | site/package.json | site/bun.lock | site/bunfig.toml) full=1 code=1 ;;
    *.md | LICENSE | docs/* | assets/* | .github/*) ;;
    *) code=1 ;;
    esac
done

names=()
pids=()
failed=()
printed=0
run() {
    if [[ $dry_run -eq 1 ]]; then
        echo "$1"
        return
    fi
    "${@:2}" </dev/null >"$logs/${#names[@]}" 2>&1 &
    pids+=($!)
    names+=("$1")
}
finish() {
    for (( ; printed < ${#names[@]}; printed++)); do
        wait "${pids[$printed]}" || failed+=("${names[$printed]}")
        cat "$logs/$printed"
    done
}
# WARNING: a step marked code reads only code, so a diff with no code skips it.
static() {
    [[ $tests_only -eq 0 && ( $1 == any || $code -eq 1 ) ]] && run "${@:2}"
}

[[ $dry_run -eq 1 ]] || run "bun install" bash -c 'bun install --frozen-lockfile --silent && cd site && bun install --frozen-lockfile --silent'
finish
static code "shell syntax" bash scripts/lint/check-syntax.sh scripts/*.sh scripts/*/*.sh scripts/*/*/*.sh .agents/skills/*/scripts/*.sh .githooks/pre-push .githooks/pre-commit
static any lint-shell bash scripts/lint/lint-shell.sh
static code lint-colors bash scripts/lint/lint-colors.sh
static code lint-callbacks bash scripts/lint/lint-callbacks.sh
static any lint-claims bash scripts/lint/lint-claims.sh
[[ $comment_lint -eq 0 ]] || static code lint-comments bash scripts/lint/lint-comments.sh
static any check-docs node scripts/lint/check-docs.mjs
static any check-comments node scripts/lint/check-comments.mjs
static code lint-casts bash scripts/lint/lint-casts.sh
static code lint-core-imports bash scripts/lint/lint-core-imports.sh
static code lint-concurrency bash scripts/lint/lint-concurrency.sh
static code lint-sleeps bash scripts/lint/lint-sleeps.sh
static code lint-wrappers bash scripts/lint/lint-wrappers.sh
static any lint-paths bash scripts/lint/lint-paths.sh
static any check-env node scripts/lint/check-env.mjs
static any check-git-auth node scripts/lint/check-git-auth.mjs
static any check-root node scripts/lint/check-root.mjs
static any check-dotfolders node scripts/lint/check-dotfolders.mjs
static any check-folders node scripts/lint/check-folders.mjs
static any check-bunfig node scripts/lint/check-bunfig.mjs
static any check-whats-new node scripts/lint/check-whats-new.mjs
static any check-workflows node scripts/lint/check-workflows.mjs
static any check-dependabot node scripts/lint/check-dependabot.mjs
static any check-pass-reuse node scripts/lint/check-pass-reuse.mjs
static any check-site-tags bun .agents/skills/verify-ciel/scripts/check-tags.mjs
static any check-verify-features node .agents/skills/verify-ciel/scripts/check-features.mjs
static code knip node_modules/.bin/knip --treat-config-hints-as-errors
static code oxlint node_modules/.bin/oxlint --deny-warnings
static code oxfmt bun run format --check
static code check-types node scripts/lint/check-types.mjs
finish

tests=(
    scripts/lint/tests/check-lint-*.sh
    scripts/check-cleanup-branches.sh
    scripts/check-mutant-result.sh
    scripts/check-pre-push.sh
    scripts/check-checks-lock.sh
    scripts/check-scope.sh
    scripts/check-build-number.sh
    scripts/check-fetch.sh
    scripts/check-earlier-pass.sh
    scripts/release/check-dmg.sh
    scripts/release/check-whats-new-version.sh
    scripts/release/check-release-notes.sh
    scripts/release/check-tag-absent.sh
    .agents/skills/verify-ciel/scripts/check-helpers.sh
)
# WARNING: a test can write a file into the tree, so the tests start after the static checks that read the tree.
if [[ $full -eq 1 ]]; then
    for test in "${tests[@]}"; do run "$test" bash "$test"; done
elif [[ $code -eq 1 ]]; then
    # WARNING: the scripts name the files that they run and read, so a test runs when the diff has the test, a file that the test names, or a file that a script named by the test names.
    # WARNING: git grep exits 1 when nothing matches. Any other failure would select no test, so then every test runs.
    # WARNING: a test can name a folder of a lint and not each file in it, so a changed file under scripts/ or .agents/ also adds each folder above it that is 3 or more levels deep.
    words=()
    for file in "${changed[@]}"; do
        words+=(-e "${file##*/}")
        folder="$file"
        while [[ $folder == scripts/*/*/* || $folder == .agents/*/*/* ]]; do
            folder="${folder%/*}"
            words+=(-e "$folder")
        done
    done
    git grep --untracked -z -l -F -w "${words[@]}" -- scripts .githooks ':(glob).agents/skills/*/scripts/**' ':!scripts/check-fast.sh' >"$logs/touched"
    status=$?
    touched=()
    while IFS= read -r -d '' file; do touched+=("$file"); done <"$logs/touched"
    for file in ${touched[@]+"${touched[@]}"}; do words+=(-e "${file##*/}"); done
    git grep --untracked -z -l -F -w "${words[@]}" -- "${tests[@]}" >"$logs/named"
    named_status=$?
    [[ $named_status -le 1 ]] || status=$named_status
    # WARNING: the bash of macOS is 3.2 and has no associative arrays, so each test is compared with each selected path. A path can have a newline, so the paths stay whole in an array.
    selected=("${changed[@]}" ${touched[@]+"${touched[@]}"})
    while IFS= read -r -d '' file; do selected+=("$file"); done <"$logs/named"
    for test in "${tests[@]}"; do
        for file in "${selected[@]}"; do
            if [[ $status -gt 1 || $file == "$test" ]]; then
                run "$test" bash "$test"
                break
            fi
        done
    done
fi
finish

if [[ ${#failed[@]} -gt 0 ]]; then
    printf 'check-fast: failed: %s\n' "$(IFS=,; echo "${failed[*]}" | sed 's/,/, /g')" >&2
    exit 1
fi
[[ $dry_run -eq 1 ]] || echo "check-fast: ok"
