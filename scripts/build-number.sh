#!/bin/bash
set -euo pipefail
# WARNING: Sparkle offers an update only for a higher CFBundleVersion, so the number must grow with each commit on main.
if [[ "$(git rev-parse --show-toplevel 2>/dev/null)" == "$(pwd -P)" ]] &&
    stamp="$(TZ=UTC git log -1 --format=%cd --date=format-local:%y%m%d%H%M 'HEAD^{commit}' 2>/dev/null)" && [[ -n "$stamp" ]]; then
    printf '%s\n' "$stamp"
else
    date -u +%y%m%d%H%M
fi
