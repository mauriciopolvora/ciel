#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-job-inputs.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
jobs=(check app mutants-1 mutants-2 coverage-dead-code)
failures=0
fail() {
    printf 'check-job-inputs: %s\n' "$1" >&2
    failures=$((failures + 1))
}
index="$(git rev-parse --path-format=absolute --git-path index)"
git_dir="$(git rev-parse --absolute-git-dir)"
blob="$(printf 'changed\n' | git hash-object -w --stdin)"

# WARNING: each case changes a copy of the index, because the script hashes the index and not the working tree.
changes() {
    local file="$1" want="$2" job before after got=""
    cp "$index" "$scratch/index"
    GIT_INDEX_FILE="$scratch/index" git update-index --add --cacheinfo "100644,$blob,$file"
    for job in "${jobs[@]}"; do
        before="$(bash scripts/job-inputs.sh "$job")"
        after="$(GIT_INDEX_FILE="$scratch/index" bash scripts/job-inputs.sh "$job")"
        [[ "$before" =~ ^[0-9a-f]{40}$ && "$after" =~ ^[0-9a-f]{40}$ ]] || fail "$job has the hash \"$before\", then \"$after\"."
        [[ "$before" == "$after" ]] || got+="$job "
    done
    [[ "${got% }" == "$want" ]] || fail "a change of $file reruns \"${got% }\", expected \"$want\"."
}
for file in README.md docs/releasing.md site/public/index.html e2e/new.spec.ts bun.lock scripts/check-fast.sh .github/workflows/nightly.yml; do
    changes "$file" ""
done
for file in Sources/CielCore/New.swift Tests/CielCoreTests/New.swift Package.resolved .github/workflows/checks.yml .github/workflows/actions.lock scripts/job-inputs.sh docs/.gitattributes; do
    changes "$file" "${jobs[*]}"
done
changes Resources/Info.plist "${jobs[*]}"
changes .agents/skills/verify-ciel/features/settings.md "check mutants-1 mutants-2 coverage-dead-code"
changes .agents/skills/verify-ciel/scripts/ax-tree.js app
changes scripts/build.sh app
changes scripts/check.sh "check app"
changes scripts/format.sh check
changes scripts/release/dmg.sh app
changes scripts/mutants.sh "mutants-1 mutants-2"
changes scripts/coverage.sh coverage-dead-code
changes .periphery.yml coverage-dead-code

cp "$index" "$scratch/index"
GIT_INDEX_FILE="$scratch/index" git update-index --force-remove LICENSE
! GIT_INDEX_FILE="$scratch/index" bash scripts/job-inputs.sh app >/dev/null 2>&1 || fail "a listed path that git does not track passes."
! bash scripts/job-inputs.sh verify >/dev/null 2>&1 || fail "a job with no list passes."

git checkout-index -a --prefix="$scratch/tree/"
prune() { env "$@" GIT_DIR="$git_dir" GIT_WORK_TREE="$scratch/tree" bash "$scratch/tree/scripts/job-inputs.sh" --prune app; }
! prune -u CI 2>/dev/null || fail "--prune runs outside CI."
[[ -e "$scratch/tree/README.md" ]] || fail "--prune deletes files outside CI."
prune CI=true
[[ -f "$scratch/tree/Package.swift" && -f "$scratch/tree/scripts/build.sh" ]] || fail "--prune deletes an input."
[[ ! -e "$scratch/tree/README.md" && ! -e "$scratch/tree/scripts/format.sh" ]] || fail "--prune keeps a file that is not an input."

if [[ $failures -gt 0 ]]; then
    printf 'check-job-inputs: %s cases failed. Fix scripts/job-inputs.sh.\n' "$failures" >&2
    exit 1
fi
echo "check-job-inputs: ok"
