#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
root="$(cd "$here/../.." && pwd -P)"
marker=.ciel-sweep-home

usage() {
    printf 'Usage: seed-home.sh <dir> [--scale N]\nBuilds a realistic home folder under <dir> for the file index sweep: about 60000 documents\nat --scale 1 (the default), git repos with node_modules, hidden folders, caches and packages.\nThe same scale builds the same tree. Prints a JSON summary of the counts on stdout.\n' >&2
    exit 64
}

[[ $# -ge 1 && "$1" != -* ]] || usage
target="$1"
shift
scale=1
while [[ $# -gt 0 ]]; do
    case "$1" in
    --scale)
        [[ $# -ge 2 ]] || usage
        scale="$2"
        shift 2
        ;;
    *) usage ;;
    esac
done
if ! [[ "$scale" =~ ^[0-9]+(\.[0-9]+)?$ ]] || ! awk -v s="$scale" 'BEGIN { exit !(s > 0) }'; then
    echo "seed-home: --scale takes a number above 0, not $scale" >&2
    exit 64
fi

mkdir -p "$target"
target="$(cd "$target" && pwd -P)"
home="$(cd "$HOME" && pwd -P)"
case "$target" in
/ | "$home" | "$root")
    echo "seed-home: $target is /, your home folder or this repo. Pass a folder of its own, for example \$HOME/sweep-home." >&2
    exit 64
    ;;
esac
if [[ -e "$target/$marker" ]]; then
    rm -rf "$target"
    mkdir -p "$target"
elif [[ -n "$(ls -A "$target")" ]]; then
    echo "seed-home: $target holds files that seed-home.sh did not write. Pass an empty or new folder." >&2
    exit 1
fi

work="$(mktemp -d "$(dirname "$target")/.$(basename "$target").seed.XXXXXX")"
mkdir "$work/stamps"
trap 'rm -rf "$work"' EXIT
cd "$target"
: >"$marker"

started=$SECONDS
echo "seed-home: planning the tree at scale $scale" >&2
awk -v scale="$scale" -f "$here/home.awk" >"$work/manifest.tsv"

echo "seed-home: writing $(grep -c '^F' "$work/manifest.tsv") files" >&2
awk -F'\t' '$1 == "D" { print $3 }' "$work/manifest.tsv" | tr '\n' '\0' | xargs -0 mkdir -p
awk -F'\t' '
$1 == "F" {
    path = $3
    name = path
    sub(/.*\//, "", name)
    repo = path
    sub(/\/[^\/]*$/, "", repo)
    sub(/.*\//, "", repo)
    if (name == "package.json") {
        printf "{\n  \"name\": \"%s\",\n  \"version\": \"1.%d.0\",\n  \"private\": true,\n  \"scripts\": { \"dev\": \"vite\", \"build\": \"tsc && vite build\", \"test\": \"vitest\" }\n}\n", repo, length(path) % 9 > path
    } else if (name == "README.md") {
        printf "%c %s\n\nSetup: run make install, then make dev.\n", 35, repo > path
    } else {
        printf "%s\n", name > path
    }
    close(path)
}' "$work/manifest.tsv"
written=$SECONDS

copies=0
if ! command -v bun >/dev/null; then
    echo "seed-home: bun is not installed, so the repos get no node_modules." >&2
elif [[ "$(uname -s)" != Darwin ]]; then
    echo "seed-home: cp -c (APFS clone) needs macOS, so the repos get no node_modules." >&2
else
    echo "seed-home: installing the site packages once" >&2
    (cd "$root/site" && bun install --frozen-lockfile --silent)
    while IFS= read -r repo; do
        cp -cR "$root/site/node_modules" "$repo/node_modules"
        copies=$((copies + 1))
    done < <(awk -F'\t' '$1 == "R" { print $3 }' "$work/manifest.tsv")
    echo "seed-home: cloned node_modules into $copies repos" >&2
fi
cloned=$SECONDS

echo "seed-home: setting modification dates" >&2
LC_ALL=C sort -t "$(printf '\t')" -k2,2 "$work/manifest.tsv" | awk -F'\t' -v out="$work/stamps" '
$1 != "R" {
    if ($2 != last) {
        if (last != "") close(out "/" last)
        last = $2
    }
    print $3 > (out "/" last)
}'
for list in "$work"/stamps/*; do
    tr '\n' '\0' <"$list" | xargs -0 touch -t "${list##*/}"
done
dated=$SECONDS

find . -type f -name CACHEDIR.TAG | sed 's|^\./||; s|/CACHEDIR\.TAG$||' >"$work/cachedirs"
{
    find . -mindepth 1 -type d | sed 's|^\./|d |'
    find . -mindepth 1 ! -type d | sed 's|^\./|f |'
} | awk -v scale="$scale" -v copies="$copies" -v cachedirs="$work/cachedirs" \
    -v generate=$((written - started)) -v clone=$((cloned - written)) -v mtimes=$((dated - cloned)) -v total=$((SECONDS - started)) '
function tree(path, i) {
    if (path ~ /(^|\/)node_modules(\/|$)/) return "node_modules"
    for (i = 1; i <= ntagged; i++) if (index(path, tagged[i]) == 1) return "cachedir_contents"
    if (path ~ /\.(app|bundle|framework|photoslibrary|xcodeproj|xcworkspace)\//) return "package_contents"
    if (path ~ /^Library\/Caches(\/|$)/) return "library_caches"
    if (path ~ /(^|\/)\./) return "hidden"
    if (path ~ /^Library\/Mobile Documents\/com~apple~CloudDocs(\/|$)/) return "icloud"
    if (path ~ /^Library(\/|$)/) return "library"
    return "visible"
}
BEGIN {
    while ((getline line < cachedirs) > 0) tagged[++ntagged] = line "/"
    ntrees = split("visible icloud library hidden library_caches package_contents cachedir_contents node_modules", trees, " ")
    split("0 0 1 1 1 1 1 1", skipped, " ")
}
{
    kind = substr($0, 1, 1)
    count[tree(substr($0, 3)), kind]++
    count["all", kind]++
}
END {
    printf "{\n  \"scale\": %s,\n  \"node_modules_copies\": %d,\n  \"files\": %d,\n  \"directories\": %d,\n  \"trees\": {\n", scale, copies, count["all", "f"], count["all", "d"]
    for (i = 1; i <= ntrees; i++) {
        t = trees[i]
        printf "    \"%s\": { \"files\": %d, \"directories\": %d, \"expected_skipped\": %s }%s\n", t, count[t, "f"], count[t, "d"], (skipped[i] ? "true" : "false"), (i < ntrees ? "," : "")
        if (skipped[i]) { files += count[t, "f"]; dirs += count[t, "d"] }
    }
    printf "  },\n  \"expected_skipped\": { \"files\": %d, \"directories\": %d },\n", files, dirs
    printf "  \"seconds\": { \"generate\": %d, \"node_modules\": %d, \"mtimes\": %d, \"total\": %d }\n}\n", generate, clone, mtimes, total
    printf "seed-home: %d files and %d directories, %d files and %d directories in trees an index skips, in %d s\n", count["all", "f"], count["all", "d"], files, dirs, total > "/dev/stderr"
}'
