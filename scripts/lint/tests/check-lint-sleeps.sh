#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/check-lint-sleeps.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
git ls-files -z -- 'Sources/*.swift' 'Tests/*.swift' scripts/lint/lint-sleeps.sh scripts/lint/sleep-baseline.txt |
    tar -cf "$scratch/repo.tar" --null -T -
expect() {
    rm -rf "$scratch/repo" && mkdir "$scratch/repo" && tar -xf "$scratch/repo.tar" -C "$scratch/repo"
    (cd "$scratch/repo" && git init -q && eval "$4" && git add -A) ||
        { printf 'check-lint-sleeps: %s: the command that breaks the copy failed.\n' "$1" >&2; exit 1; }
    status=0 && (cd "$scratch/repo" && bash scripts/lint/lint-sleeps.sh) 2>"$scratch/err" || status=$?
    if [ "$status" != "$2" ] || ! { [ -z "$3" ] || grep -qF -- "$3" "$scratch/err"; }; then
        printf 'check-lint-sleeps: %s: expected exit %s with "%s", got exit %s:\n' "$1" "$2" "$3" "$status" >&2
        cat "$scratch/err" >&2 && exit 1
    fi
}
expect 'the repo as it is' 0 '' ':'
expect 'a new Task.sleep' 1 'now:      1|Tests/CielCoreTests/Nap.swift' \
    'printf "func nap() async throws { try await Task.sleep(for: .milliseconds(300)) }\n" >Tests/CielCoreTests/Nap.swift'
expect 'a Task.sleep on two lines' 1 'now:      1|Tests/CielCoreTests/Nap.swift' \
    'printf "func nap() async throws {\n    try await Task\n        .sleep(nanoseconds: 1)\n}\n" >Tests/CielCoreTests/Nap.swift'
expect 'a Thread.sleep and a usleep' 1 'now:      2|Tests/CielCoreTests/Nap.swift' \
    'printf "func nap() { Thread.sleep(forTimeInterval: 0.1); usleep(100) }\n" >Tests/CielCoreTests/Nap.swift'
expect 'one more sleep in a listed file' 1 'waitUntil or waitFor' \
    'printf "func nap() async throws { try await Task.sleep(for: .seconds(1)) }\n" >>Tests/CielAppTests/Dictation/DictationTests.swift'
expect 'a removed sleep' 1 'baseline: 1|Tests/CielCoreTests/Calm.swift' \
    'printf "func calm() {}\n" >Tests/CielCoreTests/Calm.swift && printf "1|Tests/CielCoreTests/Calm.swift\n" >>scripts/lint/sleep-baseline.txt'
expect 'a sleep in the wait helper' 0 '' \
    'printf "func nap() async throws { try await Task.sleep(for: .milliseconds(1)) }\n" >>Tests/CielAppTests/Support/WaitUntil.swift'
expect 'a sleep in Sources' 0 '' \
    'printf "func nap() async throws { try await Task.sleep(for: .seconds(1)) }\n" >Sources/CielCore/Nap.swift'
expect 'a fake clock with a sleep method' 0 '' \
    'printf "struct Clock { var now = 0.0; mutating func sleep(for interval: Double) { now += interval } }\n" >Tests/CielCoreTests/Clock.swift'
