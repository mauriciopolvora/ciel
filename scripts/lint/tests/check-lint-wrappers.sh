#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

# WARNING: a hook sets GIT_DIR and other git variables, which would point the scratch repo at the real one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-wrappers.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0

expect() {
    local want="$1" name="$2" root="$3" output status=0
    output="$(bash "$root/scripts/lint/lint-wrappers.sh" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" ]]; then
        printf 'FAIL %s: exit %s, expected %s. Lint output:\n%s\n' "$name" "$status" "$want" "$output"
        failures=$((failures + 1))
    fi
}

tree() {
    local root="$scratch/$1" path="$2" line="$3"
    mkdir -p "$root/scripts/lint" "$root/Sources/CielCore" "$(dirname "$root/$path")"
    cp scripts/lint/lint-wrappers.sh scripts/lint/comment-lines.awk "$root/scripts/lint/"
    printf 'import Foundation\n' >"$root/Sources/CielCore/Clean.swift"
    printf 'import Foundation\n%s\n' "$line" >"$root/$path"
    git -C "$root" init -q
    git -C "$root" add -A
    printf '%s\n' "$root"
}

expect 1 "UserDefaults in the app" "$(tree app Sources/Ciel/Other.swift 'let a = UserDefaults.standard')"
expect 1 "UserDefaults in another CielCore file" "$(tree core Sources/CielCore/Other.swift 'let a = UserDefaults(suiteName: "x")')"
expect 1 "UserDefaults in the benchmarks" "$(tree bench Sources/CielBenchmarks/Other.swift 'let a: UserDefaults = .standard')"
expect 1 "a CFPreferences call" "$(tree cf Sources/Ciel/Other.swift 'let a = CFPreferencesCopyAppValue(k, d)')"
expect 1 "an AppStorage property" "$(tree appstorage Sources/Ciel/Other.swift '@AppStorage("a") var a = false')"
expect 1 "NSUbiquitousKeyValueStore" "$(tree icloud Sources/Ciel/Other.swift 'let a = NSUbiquitousKeyValueStore.default')"
expect 1 "UserDefaults after a closed block comment" "$(tree closed Sources/Ciel/Other.swift '/* a */ let a = UserDefaults.standard')"
expect 0 "UserDefaults in the wrapper" "$(tree wrapper Sources/CielCore/SettingsStore.swift 'let a = UserDefaults.standard')"
expect 0 "UserDefaults in a test" "$(tree test Tests/CielAppTests/Other.swift 'let a = UserDefaults.standard')"
expect 0 "UserDefaults in a line comment" "$(tree line Sources/Ciel/Other.swift 'let a = 1 // UserDefaults.standard')"
expect 0 "UserDefaults in a block comment" "$(tree block Sources/Ciel/Other.swift $'/*\nUserDefaults.standard\n*/')"
expect 0 "UserDefaults in a string" "$(tree string Sources/Ciel/Other.swift 'let a = "UserDefaults"')"
expect 1 "UserDefaults in a string interpolation" "$(tree interpolation Sources/Ciel/Other.swift 'let a = "\(UserDefaults.standard.bool(forKey: "b"))"')"
expect 1 "UserDefaults in a raw string interpolation" "$(tree raw-interpolation Sources/Ciel/Other.swift 'let a = #"b \#(UserDefaults.standard)"#')"
expect 1 "UserDefaults in a multiline string interpolation" "$(tree multiline-interpolation Sources/Ciel/Other.swift $'let a = """\n\\(UserDefaults.standard)\n"""')"
expect 0 "UserDefaults after an escaped quote in a raw string" "$(tree raw-quote Sources/Ciel/Other.swift 'let a = #"b \#"# UserDefaults c"#')"
expect 1 "UserDefaults after a regex literal with slashes" "$(tree after-regex Sources/Ciel/Other.swift 'let a = #/https://b/#; let c = UserDefaults.standard')"
expect 0 "UserDefaults in a regex literal" "$(tree regex Sources/Ciel/Other.swift 'let a = #/UserDefaults/#')"
expect 0 "a name with a non-ASCII letter" "$(tree non-ascii Sources/Ciel/Other.swift 'let caféUserDefaults = 1')"
expect 0 "a longer name" "$(tree longer Sources/Ciel/Other.swift 'let a = MyUserDefaultsStore()')"
expect 1 "UserDefaults after a non-ASCII operator" "$(tree operator Sources/Ciel/Other.swift 'let a = √UserDefaults.standard.double(forKey: "b")')"
expect 1 "UserDefaults in a file with a tab in its name" "$(tree tab $'Sources/Ciel/A\tB.swift' 'let a = UserDefaults.standard')"
broken="$(tree broken Sources/Ciel/Other.swift 'let a = UserDefaults.standard')"
printf '{ print FILENAME "\\t" FNR "\\t" $0 }\nEND { exit 3 }\n' >"$broken/scripts/lint/comment-lines.awk"
expect 2 "a scanner that fails after it finds a use" "$broken"
expect 1 "an environment read in the app" "$(tree env-app Sources/Ciel/Other.swift 'let a = ProcessInfo.processInfo.environment["A"]')"
expect 1 "getenv in CielCore" "$(tree getenv Sources/CielCore/Other.swift 'let a = getenv("A")')"
expect 1 "setenv in the app" "$(tree setenv Sources/Ciel/Other.swift 'setenv("A", "b", 1)')"
expect 1 "environ in the benchmarks" "$(tree environ Sources/CielBenchmarks/Other.swift 'let a = environ')"
expect 0 "an environment read in the env wrapper" "$(tree env-wrapper Sources/CielCore/LaunchEnvironment.swift 'let a = ProcessInfo.processInfo.environment')"
expect 0 "a name that starts with environment" "$(tree env-longer Sources/Ciel/Other.swift 'let a = b.environmentName')"
expect 0 "a variable name in a string" "$(tree env-string Sources/Ciel/Other.swift 'let a = "getenv"')"
expect 1 "UserDefaults in the env wrapper" "$(tree crossed Sources/CielCore/LaunchEnvironment.swift 'let a = UserDefaults.standard')"
expect 1 "getenv after a non-ASCII operator" "$(tree env-operator Sources/Ciel/Other.swift 'let a = √getenv("A")')"
expect 0 "a name with a non-ASCII letter before environ" "$(tree env-non-ascii Sources/Ciel/Other.swift 'let caféenviron = 1')"
expect 0 "the SwiftUI environment modifier" "$(tree env-modifier Sources/Ciel/Other.swift 'let a = b.environment(\.c, d)')"
expect 1 "unsetenv" "$(tree unsetenv Sources/Ciel/Other.swift 'unsetenv("A")')"
expect 1 "putenv" "$(tree putenv Sources/Ciel/Other.swift 'putenv(a)')"
expect 1 "_NSGetEnviron" "$(tree nsgetenviron Sources/Ciel/Other.swift 'let a = _NSGetEnviron()')"
expect 1 "a backticked environment property" "$(tree env-backtick Sources/Ciel/Other.swift 'let a = ProcessInfo.processInfo.`environment`["A"]')"
expect 1 "a qualified backticked getenv" "$(tree env-backtick-getenv Sources/Ciel/Other.swift 'let a = Darwin.`getenv`("A")')"
expect 1 "a backticked UserDefaults" "$(tree backtick Sources/Ciel/Other.swift 'let a = `UserDefaults`.standard')"
expect 1 "the ProcessInfo environment key path" "$(tree env-keypath Sources/Ciel/Other.swift 'let a = \ProcessInfo.environment')"
expect 1 "a ProcessInfo instance" "$(tree env-instance Sources/Ciel/Other.swift 'let a = ProcessInfo().environment')"
expect 1 "a Process instance" "$(tree env-process Sources/Ciel/Other.swift 'let a = Process().environment')"
expect 0 "an environment property of another type" "$(tree env-other Sources/Ciel/Other.swift 'let a = Configuration().environment')"
expect 0 "an environment key path of another type" "$(tree env-other-keypath Sources/Ciel/Other.swift 'let a: KeyPath<Configuration, Int> = \.environment')"
expect 0 "an environment argument label" "$(tree env-label Sources/Ciel/Other.swift 'func a(environment: Int) { print(environment) }')"
expect 0 "a name with an emoji before getenv" "$(tree env-emoji Sources/Ciel/Other.swift 'let 🐱getenv = 1')"
expect 0 "a name with an emoji before UserDefaults" "$(tree emoji Sources/Ciel/Other.swift 'let 🐱UserDefaults = 1')"
expect 1 "a ProcessInfo alias" "$(tree env-alias Sources/Ciel/Other.swift $'let info = ProcessInfo.processInfo\nlet a = info.environment["A"]')"
expect 1 "ProcessInfo as an argument" "$(tree env-argument Sources/Ciel/Other.swift 'run(ProcessInfo.processInfo)')"
expect 1 "an environment read on the next line" "$(tree env-next-line Sources/Ciel/Other.swift $'let a = ProcessInfo.processInfo\n    .environment["A"]')"
expect 1 "an environment read after a blank line and a comment" "$(tree env-gap Sources/Ciel/Other.swift $'let a = ProcessInfo\n\n    // b\n    .processInfo\n    .environment["A"]')"
expect 0 "a ProcessInfo member" "$(tree env-member Sources/Ciel/Other.swift 'let a = ProcessInfo.processInfo.thermalState')"
expect 0 "a ProcessInfo member on the next line" "$(tree env-member-next-line Sources/Ciel/Other.swift $'let a = ProcessInfo.processInfo\n    .thermalState')"
expect 0 "a processInfo property of another type" "$(tree env-property Sources/Ciel/Other.swift 'let a = Model().processInfo.environment')"
expect 1 "a backticked getenv after return" "$(tree env-return Sources/Ciel/Other.swift 'func a() { return`getenv`("A") }')"
expect 0 "a raw identifier that contains getenv" "$(tree env-raw Sources/Ciel/Other.swift 'let `configured getenv command` = 1')"
untracked="$(tree untracked Sources/Ciel/Other.swift 'let a = 1')"
printf 'let a = UserDefaults.standard\n' >"$untracked/Sources/Ciel/New.swift"
expect 0 "an untracked file" "$untracked"
expect 0 "the current tree" .

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-wrappers: %s cases failed\n' "$failures" >&2
    exit 1
fi
