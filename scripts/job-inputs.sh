#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
usage='Usage: job-inputs.sh [--prune] <job>
Prints a hash of the tracked files that a macOS job of checks.yml reads. The job reuses a pass with the same hash.
--prune deletes every other tracked file from the checkout, so a job that reads a file that is not in its list fails.
It runs only with CI set, because it also deletes files with changes that are not committed.
'
prune=0
if [[ "${1:-}" == --prune ]]; then prune=1 && shift; fi
[[ $# -eq 1 && ( $prune -eq 0 || -n "${CI:-}" ) ]] || { printf '%s' "$usage" >&2; exit 64; }

build=(
    '*.gitattributes' .github/workflows/checks.yml .github/workflows/actions.lock
    scripts/job-inputs.sh scripts/git-auth.sh scripts/resolve-packages.sh
    Package.swift Package.resolved Sources Tests
)
tests=("${build[@]}" Resources .agents/skills/verify-ciel/features scripts/test.sh)
case "$1" in
check)
    paths=(
        "${tests[@]}" .swift-format
        scripts/check.sh scripts/fetch.sh scripts/format.sh scripts/benchmark.sh
        scripts/GenerateIcon.swift scripts/release/GenerateDMGBackground.swift
        scripts/lint/lint-wrappers.sh scripts/lint/wrappers scripts/lint/tests/check-lint-wrappers.sh
        scripts/release/appcast.sh scripts/release/check-appcast.sh scripts/release/VerifyUpdate.swift
    )
    ;;
app)
    paths=(
        "${build[@]}" Resources LICENSE
        scripts/check.sh scripts/fetch.sh
        scripts/build.sh scripts/build-number.sh scripts/GenerateIcon.swift
        scripts/release/dmg.sh scripts/release/dmg-settings.py scripts/release/dmg-requirements.txt
        scripts/release/GenerateDMGBackground.swift
        .agents/skills/verify-ciel/scripts/ciel-verify.sh '.agents/skills/verify-ciel/scripts/*.js'
    )
    ;;
mutants-1 | mutants-2) paths=("${tests[@]}" scripts/mutants.sh scripts/mutant-result.sh) ;;
coverage-dead-code)
    paths=("${tests[@]}" scripts/coverage.sh scripts/coverage-summary.sh .periphery.yml scripts/fetch.sh scripts/lint/dead-code.sh)
    ;;
*)
    printf 'job-inputs: %s has no list of inputs. Add one to scripts/job-inputs.sh.\n' "$1" >&2
    exit 64
    ;;
esac

git ls-files --error-unmatch -- "${paths[@]}" >/dev/null ||
    { printf 'job-inputs: a path in the list of %s names no tracked file. Fix the list in scripts/job-inputs.sh.\n' "$1" >&2; exit 1; }
if [[ $prune -eq 1 ]]; then
    git ls-files -z -- . "${paths[@]/#/:(exclude)}" | xargs -0 rm -f --
else
    git ls-files -s -- "${paths[@]}" | git hash-object --stdin
fi
