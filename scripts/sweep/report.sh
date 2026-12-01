#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 || ! -d "$1" ]]; then
    printf 'Usage: report.sh <dir>\nReads the JSON files that the file sweep wrote in <dir> (run, seed, build, index-cold,\nindex-warm, index-posix, watch and files) and writes <dir>/report.md. A missing file\ngets a line that names it, so a failed step still leaves a report.\n' >&2
    exit 64
fi
dir="$1"
out="$dir/report.md"

values='
def rounded: if type == "number" and . != floor then (. * 100 | round / 100) else . end;
def cell($key): if type == "number" and ($key | test("bytes$"; "i")) then "\(.) (\(. / 1048576 * 10 | round / 10) MB)" else (rounded | tostring) end;
def flat: [paths(scalars) as $p | {key: ($p | map(tostring) | join(".")), value: getpath($p)}];
'

missing() {
    printf '%s is missing, so its step failed or did not run.\n\n' "$1"
}

table() {
    local file="$dir/$1.json"
    if [[ ! -s "$file" ]]; then
        missing "$1.json"
        return
    fi
    printf '| Measure | Value |\n| --- | --- |\n'
    jq -r "$values"' flat[] | . as $e | "| \($e.key) | \($e.value | cell($e.key)) |"' "$file"
    printf '\n'
}

{
    printf '# File index sweep\n\n'
    if [[ -s "$dir/run.json" ]]; then
        jq -r "$values"'
            "Commit \(.commit) at scale \(.scale), started \(.started_at). Run: \(.run_url)\n",
            "| Machine | Value |\n| --- | --- |",
            "| macOS | \(.macos) (\(.macos_build)) |",
            "| CPU | \(.cpu), \(.arch) |",
            "| Cores | \(.cores) logical, \(.physical_cores) physical |",
            "| Memory | \(.memory_bytes / 1073741824 | rounded) GB |",
            "| Xcode | \(.xcode) |",
            ""' "$dir/run.json"
    else
        missing run.json
    fi
    printf 'The runner is a virtual machine with no power sensor, so this report gives energy as CPU time and idle wakeups, not watts. Other processes on the VM add noise to the idle numbers.\n\n'

    printf '## Seeded home\n\n'
    if [[ -s "$dir/seed.json" ]]; then
        jq -r '
            "\(.files) files and \(.directories) directories. \(.expected_skipped.files) files and \(.expected_skipped.directories) directories sit in trees that an index is expected to skip. node_modules was cloned into \(.node_modules_copies) repos. Seeding took \(.seconds.total) s.\n",
            "| Tree | Files | Directories | Expected skipped |\n| --- | --- | --- | --- |",
            (.trees | to_entries[] | "| \(.key) | \(.value.files) | \(.value.directories) | \(if .value.expected_skipped then "yes" else "no" end) |"),
            ""' "$dir/seed.json"
    else
        missing seed.json
    fi

    printf '## Build\n\n'
    table build

    printf '## Full index walk\n\nCold ran after `sudo purge`. Warm ran next, on the same caches. The POSIX lister ran last, also warm. Each walk ran as with Full Disk Access, so Desktop, Documents, Downloads and iCloud Drive are in scope.\n\n'
    if [[ -s "$dir/seed.json" && -s "$dir/index-cold.json" ]]; then
        jq -rn --slurpfile seed "$dir/seed.json" --slurpfile index "$dir/index-cold.json" '
            $seed[0] as $s | $index[0] as $i |
            "Walked vs indexed vs skipped (cold, bulk): the seed wrote \($s.files) files and \($s.directories) directories, \($s.expected_skipped.files + $s.expected_skipped.directories) entries of them in trees an index is expected to skip. The walk read \($i.directories // "n/a") directories, kept \($i.entries // "n/a") entries, skipped \($i.skipped // "n/a") and was denied \($i.denied // "n/a").\n"'
    fi
    runs=()
    for run in index-cold index-warm index-posix; do
        if [[ -s "$dir/$run.json" ]]; then
            runs+=("$run")
        else
            missing "$run.json"
        fi
    done
    if [[ ${#runs[@]} -gt 0 ]]; then
        header="| Measure |"
        rule="| --- |"
        args=()
        for run in "${runs[@]}"; do
            header="$header $run |"
            rule="$rule --- |"
            args+=("$dir/$run.json")
        done
        printf '%s\n%s\n' "$header" "$rule"
        jq -rs "$values"'
            map(flat | from_entries) as $runs |
            (reduce ($runs[] | keys_unsorted[]) as $k ([]; if any(.[]; . == $k) then . else . + [$k] end))[] as $k |
            "| \($k) | \([$runs[] | .[$k] | if . == null then "n/a" else cell($k) end] | join(" | ")) |"' "${args[@]}"
        printf '\n'
    fi

    printf '## Watching\n\n'
    table watch

    printf '## Synthetic matcher and index budgets\n\n'
    table files
} >"$out"
echo "$out"
