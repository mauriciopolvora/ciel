#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift_paths=(Sources Tests scripts/GenerateIcon.swift scripts/release/GenerateDMGBackground.swift scripts/release/VerifyUpdate.swift scripts/lint/wrappers Package.swift)
case "${1:-}" in
"")
    swift format format --in-place --recursive "${swift_paths[@]}"
    bun run format
    ;;
--check)
    swift format lint --strict --recursive "${swift_paths[@]}" ||
        { printf 'format: the Swift files above are not formatted. Run: bash scripts/format.sh\n' >&2; exit 1; }
    ;;
*)
    printf 'Usage: format.sh [--check]\nFormats the Swift, TypeScript and JavaScript files. --check changes no file and fails on a Swift file that needs formatting. check-fast.sh checks the other files with bun fmt.\n' >&2
    exit 64
    ;;
esac
