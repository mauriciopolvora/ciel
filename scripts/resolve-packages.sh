#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for try in 1 2 3; do
    if swift package resolve --force-resolved-versions; then exit 0; fi
    printf 'resolve-packages: try %s of 3 failed.\n' "$try" >&2
    rm -rf .build/artifacts "$HOME/Library/Caches/org.swift.swiftpm/artifacts"
    sleep $((try * 10))
done
printf '::error::swift package resolve failed 3 times. Either Package.resolved does not match Package.swift (run swift package resolve and commit Package.resolved), or a binary target download failed each time.\n' >&2
exit 1
