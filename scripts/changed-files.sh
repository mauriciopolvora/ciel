#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# -eq 0 ]] || { printf 'Usage: changed-files.sh\nPrints each file that changed since the merge base of HEAD with origin/main, and each untracked file, each followed by a NUL byte.\n' >&2; exit 64; }

# WARNING: the base comes from git, not from a stamp of the last run, so the first push of a fresh worktree also checks only the files that its branch changed.
if ! base="$(git merge-base HEAD refs/remotes/origin/main 2>/dev/null)"; then
    echo "changed-files: git finds no merge base of HEAD and origin/main. origin/main is missing, or the clone is shallow. Run git fetch origin main." >&2
    exit 1
fi
# WARNING: each path ends with a NUL byte, not a newline, so git does not quote a path with a tab, a quote or a newline in it.
git diff -z --name-only --no-renames "$base" --
git ls-files -z --others --exclude-standard
