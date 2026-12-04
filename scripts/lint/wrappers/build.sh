#!/bin/bash
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$script")/../../.."
usage='Usage: build.sh [--test]
Builds the SwiftSyntax lint of scripts/lint/wrappers and copies it to .build/lint-wrappers/lint-wrappers in this checkout. With --test, it also runs the Swift tests of the package.
'
[[ $# -eq 0 || ( $# -eq 1 && $1 == --test ) ]] || { printf '%s' "$usage" >&2; exit 64; }

command -v swift >/dev/null || { echo "lint-wrappers: found no swift on PATH. Install Swift 6.1 or later (https://www.swift.org/install), then run it again." >&2; exit 2; }
# WARNING: a cold release build of swift-syntax takes minutes (on a 4 core Linux host: 9 minutes with whole-module optimization, 3 without it, and the lint then runs in 1.3 seconds instead of 0.4), so the build turns it off, and every worktree of this clone and each detached checkout of the pre-push hook shares one build directory in the git common dir.
build="$(git rev-parse --path-format=absolute --git-common-dir)/ciel-lint-wrappers"
lock="$build.lock"
# WARNING: two checkouts with different sources share the build directory, so the script holds a lock on it from the build to the copy of the binary, and each checkout then runs its own copy. Perl holds the lock and releases it when it exits, also on a kill, and every macOS and Linux host has it.
if [[ "${CIEL_LINT_WRAPPERS_LOCK:-}" != "$lock" ]]; then
    mkdir -p "$build"
    CIEL_LINT_WRAPPERS_LOCK="$lock" exec perl -MFcntl=:flock -e '
        open(my $lock, ">>", shift) or die "lint-wrappers: cannot open the build lock: $!\n";
        flock($lock, LOCK_EX) or die "lint-wrappers: cannot lock the build: $!\n";
        system { $ARGV[0] } @ARGV;
        exit($? == -1 ? 127 : ($? & 127) ? 128 + ($? & 127) : $? >> 8);
    ' "$lock" bash "$script" "$@"
fi

# WARNING: Swift 6.4 builds with swift-build by default, which fails on -no-whole-module-optimization, so the build names the native build system.
flags=(-c release --build-system native --package-path scripts/lint/wrappers --scratch-path "$build" --only-use-versions-from-resolved-file -Xswiftc -no-whole-module-optimization)
if ! output="$(swift build "${flags[@]}" --product lint-wrappers 2>&1)"; then
    printf '%s\n%s\nlint-wrappers: cannot build scripts/lint/wrappers. Fix the build error above.\n' "$output" "$(swift --version 2>&1)" >&2
    exit 2
fi
mkdir -p .build/lint-wrappers
cp "$build/release/lint-wrappers" .build/lint-wrappers/lint-wrappers.new
mv -f .build/lint-wrappers/lint-wrappers.new .build/lint-wrappers/lint-wrappers
[[ $# -eq 1 ]] || exit 0

if ! output="$(swift test "${flags[@]}" --disable-testable-imports 2>&1)"; then
    printf '%s\nlint-wrappers: the Swift tests of scripts/lint/wrappers failed. Fix the failures above.\n' "$output" >&2
    exit 1
fi
if ! grep -qE 'Test run with [1-9][0-9]* tests? passed' <<<"$output"; then
    printf '%s\nlint-wrappers: the Swift tests of scripts/lint/wrappers ran no Swift Testing test. Add the tests back.\n' "$output" >&2
    exit 1
fi
