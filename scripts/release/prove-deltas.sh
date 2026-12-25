#!/bin/bash
# WARNING: release.yml runs this before it reads a secret. The key, the apps and gh are stand-ins, and it publishes nothing.
set -euo pipefail
cd "$(dirname "$0")/../.."
# WARNING: macOS ships LibreSSL, which cannot create Ed25519 keys.
openssl="$(brew --prefix openssl@3)/bin/openssl"
work="$(mktemp -d "$PWD/.build/prove-deltas.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
fail() { printf 'Delta proof: %s\n' "$1" >&2; exit 1; }
"$openssl" genpkey -algorithm ed25519 -outform DER -out "$work/key.der"
printf 'SPARKLE_PRIVATE_ED_KEY=%s\n' "$(tail -c 32 "$work/key.der" | base64)" >"$work/key.env"
cp Resources/Info.plist "$work/Info.plist"
plutil -replace SUPublicEDKey -string "$("$openssl" pkey -inform DER -in "$work/key.der" -pubout -outform DER | tail -c 32 | base64)" \
    "$work/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$work/Info.plist")"
binary_delta=.build/artifacts/sparkle/Sparkle/bin/BinaryDelta
printf 'int main(void) { return 0; }\n' >"$work/main.c"
xcrun clang -o "$work/main" "$work/main.c"
make_app() {
    local contents="$1/Ciel.app/Contents"
    mkdir -p "$contents/MacOS" "$contents/Resources"
    cp "$work/main" "$contents/MacOS/Ciel"
    cp -R Resources/Fonts "$contents/Resources/Fonts"
    printf 'build %s\n' "$2" >"$contents/Resources/build.txt"
    cp "$work/Info.plist" "$contents/Info.plist"
    plutil -replace CFBundleVersion -string "$2" "$contents/Info.plist"
    codesign --force --sign - "$1/Ciel.app"
}
zip_app() { ditto -c -k --sequesterRsrc --keepParent "$1/Ciel.app" "$2"; }
make_app "$work/new" 30
make_app "$work/old" 20
make_app "$work/changed" 10
printf 'changed after signing\n' >"$work/changed/Ciel.app/Contents/Resources/build.txt"
mkdir "$work/previous" "$work/release" "$work/none"
zip_app "$work/old" "$work/previous/Ciel-0.0.3-arm64.zip"
zip_app "$work/changed" "$work/previous/Ciel-0.0.2-arm64.zip"
printf 'half a download' >"$work/previous/Ciel-0.0.1-arm64.zip"
new="$work/new/Ciel.app" release="$work/release"
deltas_of() { bash scripts/release/deltas.sh "$1" "$2" "$release" >"$work/deltas.out" 2>&1; }

printf 'a delta of an earlier run' >"$release/Ciel-$version-from-1.delta"
deltas_of "$new" "$work/none" || fail "deltas.sh fails with no previous zip, so it would stop a release: $(cat "$work/deltas.out")"
[[ -z "$(ls -A "$release")" ]] || fail "deltas.sh with no previous zip leaves files: $(ls -A "$release")"
deltas_of "$new" "$work/previous" || fail "a zip with no usable app stops the release: $(cat "$work/deltas.out")"
delta="$release/Ciel-$version-from-20.delta"
[[ "$(ls -A "$release")" == "$(basename "$delta")" ]] || fail "deltas.sh made other files than one delta from build 20: $(cat "$work/deltas.out")"
for skipped in 0.0.1 0.0.2; do
    grep -q "^No delta from Ciel-$skipped-arm64: " "$work/deltas.out" || fail "deltas.sh does not say that it skipped $skipped."
done
[[ "$("$binary_delta" info "$delta")" == 'Patch version 4.'* ]] || fail 'the delta is not in format 4, which the Sparkle of each release can apply.'
printf 'PASS deltas.sh skips a broken zip and a changed app, and makes a format 4 delta from the good one\n'
if "$binary_delta" apply "$work/changed/Ciel.app" "$work/wrong.app" "$delta" 2>/dev/null; then
    fail 'a delta applied to an app that it was not made from, so Sparkle would not get the full archive.'
fi

archive="$release/Ciel-$version-arm64.zip"
zip_app "$work/new" "$archive"
bash scripts/release/appcast.sh "$work/Info.plist" "$archive" "$work/key.env" "$release/appcast.xml" "$delta"
bash scripts/release/appcast.sh "$work/Info.plist" "$archive" "$work/key.env" "$work/full.xml"
if grep -q 'sparkle:deltas' "$work/full.xml"; then fail 'an appcast with no delta has a sparkle:deltas element.'; fi
verify() { bash scripts/release/verify-appcast.sh "$1" "$work/Info.plist" "$release"; }
verify "$release/appcast.xml" || fail 'verify-appcast.sh rejects a good appcast.'
listed="$(xmllint --xpath "string(//*[name()='sparkle:deltas']/enclosure[@*[name()='sparkle:deltaFrom']='20']/@url)" "$release/appcast.xml")"
"$binary_delta" apply "$work/old/Ciel.app" "$work/updated.app" "$release/${listed##*/}"
diff -r "$new" "$work/updated.app" || fail 'the delta that the appcast lists for build 20 does not rebuild the new app.'
printf 'PASS the appcast lists the full archive and a signed delta that rebuilds the new app\n'

rejects() {
    local want="$1" file="$2"
    if verify "$file" >"$work/verify.out" 2>&1; then fail "verify-appcast.sh accepts an appcast where $want"; fi
    grep -qF "$want" "$work/verify.out" || fail "verify-appcast.sh does not say \"$want\": $(cat "$work/verify.out")"
}
good="$release/appcast.xml" bad="$work/bad.xml"
sed "s/from-20.delta\" sparkle:deltaFrom=\"20\"/from-20.delta\" sparkle:deltaFrom=\"21\"/" "$good" >"$bad"
rejects 'is not the release asset' "$bad"
sed '/<sparkle:deltas>/d; /<\/sparkle:deltas>/d' "$good" >"$bad"
rejects 'does not have one full archive' "$bad"
cp "$delta" "$work/good.delta"
printf x >>"$delta"
rejects "the length of $(basename "$delta") is wrong" "$good"
# WARNING: the changed delta keeps its length, so only the signature can catch it.
{ head -c $(($(wc -c <"$work/good.delta") - 1)) "$work/good.delta"; printf '\001'; } >"$delta"
if cmp -s "$delta" "$work/good.delta"; then fail 'the changed delta is the same file, so the signature case proves nothing.'; fi
rejects "the signature of $(basename "$delta") does not match" "$good"
mv "$delta" "$work/unlisted.delta"
rejects "$(basename "$delta") is not in" "$good"
printf 'PASS verify-appcast.sh refuses a delta with a wrong source, length or signature, a missing one, and one outside sparkle:deltas\n'

# WARNING: the new app has a bad signature here, so the delta applies and only the check of the rebuilt app can refuse it.
if deltas_of "$work/changed/Ciel.app" "$work/previous"; then fail 'deltas.sh accepts a delta that rebuilds an app with a bad signature.'; fi
grep -q 'does not rebuild' "$work/deltas.out" || fail "deltas.sh fails on a bad rebuilt app without saying so: $(cat "$work/deltas.out")"
printf 'PASS deltas.sh fails on a delta that rebuilds an app with a bad signature\n'

mkdir "$work/bin"
cat >"$work/bin/gh" <<'STUB'
#!/bin/bash
if [[ "$1" == api ]]; then printf '%s\n' $FAKE_TAGS; exit "${FAKE_API_EXIT:-0}"; fi
while [[ $# -gt 0 ]]; do if [[ "$1" == --output ]]; then output="$2"; fi; if [[ "$1" == v* ]]; then tag="$1"; fi; shift; done
printf 'zip' >"$output"
[[ "$tag" != "${FAKE_BROKEN:-}" ]]
STUB
chmod +x "$work/bin/gh"
downloads() {
    local want="$1"
    shift
    env PATH="$work/bin:$PATH" "$@" bash scripts/release/previous-releases.sh 0.12.0 "$work/downloads" >"$work/downloads.out" 2>&1 ||
        fail "previous-releases.sh stops the release: $(cat "$work/downloads.out")"
    [[ "$(ls -A "$work/downloads" | xargs)" == "$want" ]] ||
        fail "previous-releases.sh left \"$(ls -A "$work/downloads" | xargs)\", expected \"$want\"."
}
tags='v0.8.0 v0.9.0 v0.12.0 nightly v0.10.0 v0.10.1'
downloads 'Ciel-0.10.0-arm64.zip Ciel-0.10.1-arm64.zip Ciel-0.9.0-arm64.zip' FAKE_TAGS="$tags"
downloads 'Ciel-0.10.0-arm64.zip Ciel-0.9.0-arm64.zip' FAKE_TAGS="$tags" FAKE_BROKEN=v0.10.1
downloads '' FAKE_TAGS="$tags" FAKE_API_EXIT=1
downloads '' FAKE_TAGS=v0.12.0
printf 'PASS previous-releases.sh gets the 3 newest other releases, and a failed list or download does not stop the release\n'
