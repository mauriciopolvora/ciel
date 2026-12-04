#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-wrappers.sh\nBuilds the SwiftSyntax lint of scripts/lint/wrappers, then fails on each Swift line under Sources that calls a wrapped API outside its wrapper file.\n' >&2; exit 64; }

command -v swift >/dev/null || { echo "lint-wrappers: found no swift on PATH. Install Swift 6.1 or later (https://www.swift.org/install), then run it again." >&2; exit 2; }
# WARNING: a cold release build of swift-syntax takes minutes (on a 4 core Linux host: 9 minutes with whole-module optimization, 3 without it, and the lint then runs in 1.3 seconds instead of 0.4), so the build turns it off, and every worktree of this clone and each detached checkout of the pre-push hook shares one build directory in the git common dir. SwiftPM locks it, so two builds at the same time wait for each other.
build="$(git rev-parse --path-format=absolute --git-common-dir)/ciel-lint-wrappers"
if ! output="$(swift build -c release --package-path scripts/lint/wrappers --scratch-path "$build" --only-use-versions-from-resolved-file -Xswiftc -no-whole-module-optimization --product lint-wrappers 2>&1)"; then
    printf '%s\n%s\nlint-wrappers: cannot build scripts/lint/wrappers. Fix the build error above.\n' "$output" "$(swift --version 2>&1)" >&2
    exit 2
fi
exec "$build/release/lint-wrappers"
