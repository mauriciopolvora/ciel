#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
root="$PWD"
work="$(mktemp -d "$root/.build/build-number.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { printf 'Build number check: %s\n' "$1" >&2; exit 1; }
git -C "$work" init -q
GIT_COMMITTER_DATE='2026-12-02T10:05:00+02:00' git -C "$work" -c user.name=check -c user.email=check@example.invalid \
    commit -q --allow-empty -m one
[[ "$(cd "$work" && bash "$root/scripts/build-number.sh")" == 2612020805 ]] ||
    fail 'a commit at 2026-12-02 08:05 UTC did not give 2612020805.'
mkdir "$work/plain"
loose="$(cd "$work/plain" && bash "$root/scripts/build-number.sh")"
(( loose < 2612020805 )) || fail "the fixed CFBundleVersion $loose of Info.plist is not lower than the commit time 2612020805."
mkdir -p "$work/copy/scripts" "$work/copy/Resources"
cp scripts/build-number.sh "$work/copy/scripts/"
printf '<plist>\n<dict>\n\t<key>CFBundleVersion</key>\n\t<string>37</string>\n</dict>\n</plist>\n' \
    >"$work/copy/Resources/Info.plist"
[[ "$(cd "$work/plain" && bash "$work/copy/scripts/build-number.sh")" == 37 ]] ||
    fail 'a plist with its key and its string on separate lines did not give its CFBundleVersion 37.'
grep -qF 'Set :CFBundleVersion $(bash scripts/build-number.sh)' scripts/build.sh ||
    fail 'scripts/build.sh does not write the build number into the app.'
grep -qF 'build=$(bash scripts/build-number.sh)' .github/workflows/release.yml ||
    fail 'release.yml does not compare the build number that scripts/build.sh writes.'
