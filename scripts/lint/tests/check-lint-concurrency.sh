#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
git ls-files -z -- Package.swift 'Sources/*.swift' 'Tests/*.swift' scripts/lint/lint-concurrency.sh scripts/lint/concurrency-baseline.txt |
    tar -cf "$scratch/repo.tar" --null -T -
expect() {
    rm -rf "$scratch/repo" && mkdir "$scratch/repo" && tar -xf "$scratch/repo.tar" -C "$scratch/repo"
    (cd "$scratch/repo" && git init -q && eval "$4" && git add -A) ||
        { printf 'check-lint-concurrency: %s: the command that breaks the copy failed.\n' "$1" >&2; exit 1; }
    status=0 && (cd "$scratch/repo" && bash scripts/lint/lint-concurrency.sh) 2>"$scratch/err" || status=$?
    if [ "$status" != "$2" ] || ! { [ -z "$3" ] || grep -qF -- "$3" "$scratch/err"; }; then
        printf 'check-lint-concurrency: %s: expected exit %s with "%s", got exit %s:\n' "$1" "$2" "$3" "$status" >&2
        cat "$scratch/err" >&2 && exit 1
    fi
}
expect 'the repo as it is' 0 '' ':'
expect 'a new unchecked Sendable' 1 'now:      1|Sources/CielCore/Box.swift' \
    'printf "final class Box: @unchecked Sendable {}\n" >Sources/CielCore/Box.swift'
expect 'an unchecked Sendable on two lines' 1 'now:      1|Sources/CielCore/Box.swift' \
    'printf "final class Box:\n    @unchecked\n    Sendable {}\n" >Sources/CielCore/Box.swift'
expect 'an escape in a new file' 1 'now:      1|Sources/CielCore/Race.swift' \
    'printf "nonisolated(unsafe) var shared = 0\n" >Sources/CielCore/Race.swift'
expect 'a nonisolated unsafe on three lines' 1 'now:      1|Sources/CielCore/Race.swift' \
    'printf "nonisolated(\n    unsafe\n) var shared = 0\n" >Sources/CielCore/Race.swift'
expect 'a removed escape' 1 'baseline: 1|Sources/CielCore/Calm.swift' \
    'printf "final class Calm: Sendable {}\n" >Sources/CielCore/Calm.swift && printf "1|Sources/CielCore/Calm.swift\n" >>scripts/lint/concurrency-baseline.txt'
expect 'Swift 5 mode' 1 'must keep swiftLanguageModes: [.v6]' \
    'sed -i.bak "s/swiftLanguageModes: \[.v6\]/swiftLanguageModes: [.v5]/" Package.swift && rm Package.swift.bak'
expect 'a minimal concurrency flag' 1 'must keep swiftLanguageModes: [.v6]' \
    'sed -i.bak "s/\.target(name: \"CielCore\")/.target(name: \"CielCore\", swiftSettings: [.unsafeFlags([\"-strict-concurrency=minimal\"])])/" Package.swift && rm Package.swift.bak'
