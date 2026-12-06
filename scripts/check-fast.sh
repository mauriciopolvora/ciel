#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
# WARNING: git sets GIT_DIR and other git variables in a hook and in rebase --exec, and they would point the scratch repos of the self-tests at this one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
case "${1:-}" in
"" | --no-comment-lint) ;;
*)
    printf 'Usage: check-fast.sh [--no-comment-lint]\nRuns the checks that need no macOS and lists each one that failed. The pre-push hook passes\n--no-comment-lint, then runs the Swift comment lint on each pushed ref tip.\n' >&2
    exit 64
    ;;
esac

failed=()
step() {
    local name="$1"
    shift
    "$@" </dev/null || failed+=("$name")
}

step "shell syntax" bash scripts/lint/check-syntax.sh scripts/*.sh scripts/*/*.sh scripts/*/*/*.sh .agents/skills/*/scripts/*.sh .githooks/pre-push .githooks/pre-commit
step lint-shell bash scripts/lint/lint-shell.sh
step check-lint-shell bash scripts/lint/tests/check-lint-shell.sh
step lint-colors bash scripts/lint/lint-colors.sh
step lint-callbacks bash scripts/lint/lint-callbacks.sh
step check-lint-callbacks bash scripts/lint/tests/check-lint-callbacks.sh
step lint-claims bash scripts/lint/lint-claims.sh
step check-lint-claims bash scripts/lint/tests/check-lint-claims.sh
step check-lint-comments bash scripts/lint/tests/check-lint-comments.sh
[[ "${1:-}" == --no-comment-lint ]] || step lint-comments bash scripts/lint/lint-comments.sh
step check-docs node scripts/lint/check-docs.mjs
step check-lint-docs bash scripts/lint/tests/check-lint-docs.sh
step check-comments node scripts/lint/check-comments.mjs
step check-lint-script-comments bash scripts/lint/tests/check-lint-script-comments.sh
step lint-casts bash scripts/lint/lint-casts.sh
step lint-core-imports bash scripts/lint/lint-core-imports.sh
step check-lint-core-imports bash scripts/lint/tests/check-lint-core-imports.sh
step lint-concurrency bash scripts/lint/lint-concurrency.sh
step check-lint-concurrency bash scripts/lint/tests/check-lint-concurrency.sh
step lint-sleeps bash scripts/lint/lint-sleeps.sh
step check-lint-sleeps bash scripts/lint/tests/check-lint-sleeps.sh
step lint-wrappers bash scripts/lint/lint-wrappers.sh
step check-lint-wrappers bash scripts/lint/tests/check-lint-wrappers.sh
step lint-paths bash scripts/lint/lint-paths.sh
step check-lint-paths bash scripts/lint/tests/check-lint-paths.sh
step check-git-auth node scripts/lint/check-git-auth.mjs
step check-lint-git-auth bash scripts/lint/tests/check-lint-git-auth.sh
step check-root node scripts/lint/check-root.mjs
step check-lint-root bash scripts/lint/tests/check-lint-root.sh
step check-dotfolders node scripts/lint/check-dotfolders.mjs
step check-lint-dotfolders bash scripts/lint/tests/check-lint-dotfolders.sh
step check-folders node scripts/lint/check-folders.mjs
step check-lint-folders bash scripts/lint/tests/check-lint-folders.sh
step check-lint-commits bash scripts/lint/tests/check-lint-commits.sh
step check-cleanup-branches bash scripts/check-cleanup-branches.sh
step check-mutant-result bash scripts/check-mutant-result.sh
step check-pre-push bash scripts/check-pre-push.sh
step check-build-number bash scripts/check-build-number.sh
step check-dmg bash scripts/release/check-dmg.sh
step check-lint-audit bash scripts/lint/tests/check-lint-audit.sh
step check-fetch bash scripts/check-fetch.sh
step check-bunfig node scripts/lint/check-bunfig.mjs
step check-lint-bunfig bash scripts/lint/tests/check-lint-bunfig.sh
step check-whats-new node scripts/lint/check-whats-new.mjs
step check-lint-whats-new bash scripts/lint/tests/check-lint-whats-new.sh
step check-whats-new-version bash scripts/release/check-whats-new-version.sh
step check-release-notes bash scripts/release/check-release-notes.sh
step check-tag-absent bash scripts/release/check-tag-absent.sh
step "bun install" bash -c 'bun install --frozen-lockfile --silent && cd site && bun install --frozen-lockfile --silent'
step knip node_modules/.bin/knip --treat-config-hints-as-errors
step oxlint node_modules/.bin/oxlint --deny-warnings
step oxfmt bun run format --check
step check-lint-casts bash scripts/lint/tests/check-lint-casts.sh
step check-workflows node scripts/lint/check-workflows.mjs
step check-dependabot node scripts/lint/check-dependabot.mjs
step check-pass-reuse node scripts/lint/check-pass-reuse.mjs
step check-earlier-pass bash scripts/check-earlier-pass.sh
step check-lint-workflows bash scripts/lint/tests/check-lint-workflows.sh
step check-types node scripts/lint/check-types.mjs
step check-lint-types bash scripts/lint/tests/check-lint-types.sh
step check-site-tags bun .agents/skills/verify-ciel/scripts/check-tags.mjs
step check-verify-features node .agents/skills/verify-ciel/scripts/check-features.mjs
step check-verify-helpers bash .agents/skills/verify-ciel/scripts/check-helpers.sh
step check-lint-features bash scripts/lint/tests/check-lint-features.sh

if [[ ${#failed[@]} -gt 0 ]]; then
    printf 'check-fast: failed: %s\n' "$(IFS=,; echo "${failed[*]}" | sed 's/,/, /g')" >&2
    exit 1
fi
echo "check-fast: ok"
