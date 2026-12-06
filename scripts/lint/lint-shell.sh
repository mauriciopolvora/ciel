#!/bin/bash
# WARNING: bash -n checks only its first file, so only scripts/lint/check-syntax.sh may call it.
set -euo pipefail
caller="$PWD"
cd "$(dirname "$0")/../.."

files=()
if [[ $# -gt 0 ]]; then
    for file in "$@"; do
        case "$file" in
            /*) files+=("$file") ;;
            *) files+=("$caller/$file") ;;
        esac
    done
else
    # WARNING: without -z, git quotes a name that holds " or \ even with core.quotePath=false.
    listed="$(git ls-files -z -- '*.sh' '*.yml' '*.yaml' '.githooks/*' | tr '\0' '\n')" || { echo "lint-shell.sh: git ls-files failed" >&2; exit 2; }
    while IFS= read -r file; do
        [[ -n "$file" ]] && files+=("./$file")
    done <<< "$listed"
fi
checked=()
for file in ${files[@]+"${files[@]}"}; do
    [[ -f "$file" && -r "$file" ]] || { echo "lint-shell.sh: cannot read $file" >&2; exit 2; }
    [[ "$file" -ef scripts/lint/check-syntax.sh || "$file" -ef scripts/lint/lint-shell.sh || "$file" -ef scripts/lint/tests/check-lint-shell.sh ]] || checked+=("$file")
done
[[ ${#checked[@]} -gt 0 ]] || exit 0

awk '
FNR == 1 { guarded = 0; nested = 0 }
/^[ \t]*#/ { next }
!nested && /^unset[ \t]+(GIT_DIR([ \t]|$)|\$\(git rev-parse --local-env-vars\)[ \t]*$)/ { guarded = 1 }
FILENAME !~ /\.ya?ml$/ && !guarded && /(^|[^A-Za-z0-9_.-])([A-Za-z_]*_)?git[^A-Za-z0-9_.-](.*[^A-Za-z0-9_.-])?init([^A-Za-z0-9_.-]|$)/ {
    printf "%s:%d: This line can make a git repo, but no line above it unsets GIT_DIR. A hook and git rebase --exec set GIT_DIR, so git in the new repo writes to this one. Add this line, not indented, after the cd at the top and above any function, subshell or heredoc: unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR\n", FILENAME, FNR
    failed = 1
    guarded = 1
}
/<<|^[ \t]*\(|\{[ \t]*$/ { nested = 1 }
/(^|[^A-Za-z0-9_.-])((ba)?sh|BASH)([^A-Za-z0-9_.-].*)?[^A-Za-z0-9_-](-[A-Za-z]*n[A-Za-z]*|noexec)([^A-Za-z0-9_-]|$)/ {
    printf "%s:%d: Check shell syntax with bash scripts/lint/check-syntax.sh <file>..., not bash -n, sh -n or -o noexec. bash -n checks only its first file.\n", FILENAME, FNR
    failed = 1
}
END { exit failed }
' "${checked[@]}"
