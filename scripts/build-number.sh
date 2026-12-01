#!/bin/bash
set -euo pipefail
# WARNING: Sparkle offers an update only for a higher CFBundleVersion, so the number must grow with each commit on main.
if [[ "$(git rev-parse --show-toplevel 2>/dev/null)" == "$(pwd -P)" ]] &&
    stamp="$(TZ=UTC git log -1 --format=%cd --date=format-local:%y%m%d%H%M 'HEAD^{commit}' 2>/dev/null)" && [[ -n "$stamp" ]]; then
    printf '%s\n' "$stamp"
else
    # WARNING: outside a git checkout, the fixed number in Info.plist is lower than any commit time, so Sparkle still offers each release.
    plist="$(dirname "$0")/../Resources/Info.plist"
    fixed="$(tr -d '\n\r\t' <"$plist" |
        sed -n 's/.*<key>CFBundleVersion<\/key> *<string> *\([0-9][0-9]*\) *<\/string>.*/\1/p')"
    [[ -n "$fixed" ]] || { echo "build-number: no CFBundleVersion in $plist" >&2; exit 1; }
    printf '%s\n' "$fixed"
fi
