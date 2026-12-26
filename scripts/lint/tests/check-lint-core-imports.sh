#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
source scripts/lint/support/self-test.sh

expect() {
    local want="$1" name="$2" root="$3" output status=0
    output="$(bash "$root/scripts/lint/lint-core-imports.sh" 2>&1)" || status=$?
    report "$want" "$name" "$status" "$output"
}

tree() {
    local root="$scratch/$1" path="$2" line="$3"
    mkdir -p "$root/scripts/lint" "$root/Sources/CielCore" "$(dirname "$root/$path")"
    cp scripts/lint/lint-core-imports.sh "$root/scripts/lint/"
    printf 'import Foundation\n' >"$root/Sources/CielCore/Clean.swift"
    printf '%s\nlet ok = 1\n' "$line" >"$root/$path"
    git -C "$root" init -q
    git -C "$root" add -A
    printf '%s\n' "$root"
}

expect 1 "AppKit in CielCore" "$(tree appkit Sources/CielCore/Other.swift 'import AppKit')"
expect 1 "SwiftUI in a CielCore subfolder" "$(tree nested Sources/CielCore/Search/Other.swift 'import SwiftUI')"
expect 1 "an indented import" "$(tree indented Sources/CielCore/Other.swift '    import AppKit')"
expect 1 "an exported import" "$(tree exported Sources/CielCore/Other.swift '@_exported import AppKit')"
expect 1 "an import of one symbol" "$(tree symbol Sources/CielCore/Other.swift 'import class AppKit.NSWorkspace')"
expect 1 "an import with an access modifier" "$(tree access Sources/CielCore/Other.swift 'internal import AppKit')"
expect 1 "a second import after a semicolon" "$(tree semicolon Sources/CielCore/Other.swift 'import Foundation; import AppKit')"
expect 0 "an import in a multiline string" "$(tree multiline Sources/CielCore/Other.swift $'let text = """\nimport AppKit\n"""')"
expect 0 "an import in a block comment" "$(tree block Sources/CielCore/Other.swift $'/*\nimport AppKit\n*/')"
expect 1 "an import right after a block comment" "$(tree gap Sources/CielCore/Other.swift 'internal/* gap */import AppKit')"
expect 0 "an import in a raw string" "$(tree raw Sources/CielCore/Other.swift 'let text = #"a"; import AppKit; "b"#')"
expect 1 "an import after a raw string" "$(tree after-raw Sources/CielCore/Other.swift 'let text = #"a "quoted" b"#; import AppKit')"
expect 0 "an import in a raw multiline string" "$(tree raw-multiline Sources/CielCore/Other.swift $'let text = #"""\nimport AppKit\n"""#')"
expect 0 "a submodule of an allowed module" "$(tree submodule Sources/CielCore/Other.swift 'import CoreServices.LaunchServices')"
expect 0 "an attribute before an allowed import" "$(tree allowed Sources/CielCore/Other.swift '@preconcurrency import CoreGraphics')"
expect 0 "AppKit in the app" "$(tree outside Sources/Ciel/Other.swift 'import AppKit')"
untracked="$(tree untracked Sources/CielCore/Other.swift 'import Foundation')"
printf 'import AppKit\n' >"$untracked/Sources/CielCore/New.swift"
expect 0 "an untracked file" "$untracked"

finish
