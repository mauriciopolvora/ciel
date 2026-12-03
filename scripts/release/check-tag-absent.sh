#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-tag-absent.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >"%s/args"\nexit "$FAKE_GIT_EXIT"\n' "$scratch" >"$scratch/git"
chmod +x "$scratch/git"

expect() {
    local want="$1" name="$2" text="$3" exit_code="$4" output status=0
    shift 4
    output="$(FAKE_GIT_EXIT="$exit_code" PATH="$scratch:$PATH" bash scripts/release/tag-absent.sh "$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "no tag of the version" "" 2 v0.8.0
if [[ "$(cat "$scratch/args")" != "ls-remote --exit-code --tags origin refs/tags/v0.8.0" ]]; then
    printf 'FAIL the git arguments: %s\n' "$(cat "$scratch/args")"
    failures=$((failures + 1))
fi
expect 1 "a tag of the version" "Tag v0.8.0 already exists" 0 v0.8.0
expect 1 "a network failure" "git ls-remote exited with 128" 128 v0.8.0
expect 1 "another git error" "git ls-remote exited with 1" 1 v0.8.0
expect 64 "a version with no v" "Usage: tag-absent.sh" 2 0.8.0
expect 64 "no version" "Usage: tag-absent.sh" 2

if [[ "$failures" -gt 0 ]]; then
    printf 'check-tag-absent: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-tag-absent: ok"
