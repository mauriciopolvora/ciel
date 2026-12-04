#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-whats-new.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0

expect() {
    local want="$1" name="$2" text="$3" root output status=0
    case_number=$((case_number + 1))
    root="$scratch/$case_number"
    mkdir -p "$root/scripts/lint" "$root/Resources/WhatsNew"
    cp scripts/lint/check-whats-new.mjs "$root/scripts/lint/"
    printf '[{"version":"0.8.0","features":[{"title":"File search","detail":"Files.","video":{"file":"file-search.mp4","label":"Files show."}}]}]\n' \
        >"$root/Resources/WhatsNew/whats-new.json"
    head -c 1000 /dev/zero >"$root/Resources/WhatsNew/file-search.mp4"
    (cd "$root/Resources/WhatsNew" && eval "$4") ||
        { printf 'check-lint-whats-new: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    output="$(node "$root/scripts/lint/check-whats-new.mjs" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "an entry and its video" "" ":"
expect 1 "an entry names a missing video" "0.8.0 names file-search.mp4, which is not in" 'rm file-search.mp4'
expect 1 "a file no entry names" "Resources/WhatsNew/old.mp4 is not named by an entry" 'head -c 10 /dev/zero >old.mp4'
expect 1 "a stray file" "Resources/WhatsNew/.DS_Store is not named by an entry" 'touch .DS_Store'
expect 1 "a folder inside" "Resources/WhatsNew/clips is not a file" 'mkdir clips'
expect 0 "a video at the limit" "" 'head -c 614400 /dev/zero >file-search.mp4'
expect 1 "a video over 600 KB" "file-search.mp4 has 614401 bytes, more than 614400" 'head -c 614401 /dev/zero >file-search.mp4'
expect 1 "a folder over 2 MB" "Resources/WhatsNew has 2" 'for n in a b c d; do head -c 600000 /dev/zero >$n.mp4; done && printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"a.mp4\",\"label\":\"L\"}},{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"b.mp4\",\"label\":\"L\"}},{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"c.mp4\",\"label\":\"L\"}},{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"d.mp4\",\"label\":\"L\"}}]}]" >whats-new.json && rm file-search.mp4'
expect 1 "a video path outside the folder" "must be a lowercase <name>.mp4 file" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"../x.mp4\",\"label\":\"L\"}}]}]" >whats-new.json'
expect 0 "a feature with no video" "" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\"},{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"file-search.mp4\",\"label\":\"L\"}}]}]" >whats-new.json'
expect 1 "a video that is null" "must be a lowercase <name>.mp4 file" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":null}]}]" >whats-new.json && rm file-search.mp4'
expect 1 "a video given as a bare file name" "must be a lowercase <name>.mp4 file" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":\"file-search.mp4\"}]}]" >whats-new.json && rm file-search.mp4'
expect 1 "a video with no label" "needs a label that says what the clip shows" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"file-search.mp4\"}}]}]" >whats-new.json'
expect 1 "a label that repeats the title" "needs a label that says what the clip shows" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"File search\",\"detail\":\"D\",\"video\":{\"file\":\"file-search.mp4\",\"label\":\"file search \"}}]}]" >whats-new.json'
expect 1 "a feature with no detail" "needs a title and a detail" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"video\":{\"file\":\"file-search.mp4\",\"label\":\"L\"}}]}]" >whats-new.json'
expect 1 "a version that is not x.y.z" "not <major>.<minor>.<patch>" 'printf "[{\"version\":\"0.8\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"file-search.mp4\",\"label\":\"L\"}}]}]" >whats-new.json'
expect 1 "two entries for one version" "two entries name version 0.8.0" 'printf "[{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"file-search.mp4\",\"label\":\"L\"}}]},{\"version\":\"0.8.0\",\"features\":[{\"title\":\"T\",\"detail\":\"D\",\"video\":{\"file\":\"file-search.mp4\",\"label\":\"L\"}}]}]" >whats-new.json'
detail() { printf 'printf "[{\\"version\\":\\"0.8.0\\",\\"features\\":[{\\"title\\":\\"%s\\",\\"detail\\":\\"%s\\",\\"video\\":{\\"file\\":\\"file-search.mp4\\",\\"label\\":\\"L\\"}}]}]" >whats-new.json' "$1" "$2"; }
expect 1 "an @ in a detail" "which GitHub turns into a mention" "$(detail T 'Thanks to @someone.')"
expect 1 "a # before a digit in a title" "which GitHub turns into a link" "$(detail 'Fixes #12' D)"
expect 1 "a dollar sign in a detail" "which GitHub can turn into math" "$(detail T 'Costs \$0.')"
expect 1 "an emoji code in a detail" "which GitHub turns into an emoji" "$(detail T 'Fast :rocket:')"
expect 0 "a # before a word and a colon before a space" "" "$(detail 'C# files' 'Settings: General, at 10:30.')"
expect 1 "a list that is not JSON" "cannot read Resources/WhatsNew/whats-new.json" 'printf "[" >whats-new.json'

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-whats-new: %s cases failed\n' "$failures" >&2
    exit 1
fi
