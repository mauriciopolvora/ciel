#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-wrappers.sh\nBuilds the SwiftSyntax lint of scripts/lint/wrappers, then fails on each Swift line under Sources that calls a wrapped API outside its wrapper file, and on a Swift test file whose count of real clock reads differs from scripts/lint/wrappers/test-clock-baseline.txt.\n' >&2; exit 64; }

bash scripts/lint/wrappers/build.sh
exec .build/lint-wrappers/lint-wrappers
