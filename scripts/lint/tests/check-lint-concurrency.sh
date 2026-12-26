#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
source scripts/lint/support/self-test.sh
git ls-files -z -- Package.swift 'Sources/*.swift' 'Tests/*.swift' scripts/lint/lint-concurrency.sh scripts/lint/concurrency-baseline.txt |
    tar -cf "$scratch/repo.tar" --null -T -
expect() {
    local root="$scratch/repo" output status=0
    unpack_copy
    git -C "$root" init -q
    edit_copy "$1" "$root" "$4"
    git -C "$root" add -A
    output="$(bash "$root/scripts/lint/lint-concurrency.sh" 2>&1)" || status=$?
    report "$2" "$1" "$status" "$output" "$3"
}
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
finish
