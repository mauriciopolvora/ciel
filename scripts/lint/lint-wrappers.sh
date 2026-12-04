#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-wrappers.sh\nFails on each Swift line under Sources that calls a wrapped API outside its wrapper file.\n' >&2; exit 64; }

rules=""
rule() { rules+="$1"$'\t'"$2"$'\t'"$3"$'\n'; }
rule Sources/CielCore/SettingsStore.swift \
    '(^|[^A-Za-z0-9_])(NSUserDefaults|UserDefaults|CFPreferences[A-Za-z]*|AppStorage|NSUbiquitousKeyValueStore)([^A-Za-z0-9_]|$)' \
    'Read and write settings through SettingsStore, and add a SettingsKey there for a new setting.'

listed="$(git ls-files -z -- 'Sources/*.swift' | tr '\0' '\n')" ||
    { echo "lint-wrappers: git ls-files failed" >&2; exit 2; }
files=()
while IFS= read -r file; do
    [[ -n "$file" && -e "$file" ]] && files+=("$file")
done <<<"$listed"
[[ ${#files[@]} -gt 0 ]] || { echo "lint-wrappers: found no Swift files under Sources" >&2; exit 2; }
for file in "${files[@]}"; do
    [[ -r "$file" ]] || { echo "lint-wrappers: cannot read $file" >&2; exit 2; }
done

# WARNING: the C locale makes awk read bytes, so the class below can mark each byte of a non-ASCII letter as part of a name.
export LC_ALL=C
status=0
awk -v emit=1 -f scripts/lint/comment-lines.awk "${files[@]}" | RULES="$rules" awk -F '\t' '
    BEGIN {
        count = split(ENVIRON["RULES"], lines, "\n")
        for (r = 1; r <= count; r++) {
            if (lines[r] == "") continue
            split(lines[r], fields, "\t")
            rules++
            wrapper[rules] = fields[1]; pattern[rules] = fields[2]; fix[rules] = fields[3]
        }
    }
    {
        code = $3
        gsub(/[\200-\377]/, "_", code)
        for (r = 1; r <= rules; r++) {
            if ($1 == wrapper[r] || code !~ pattern[r]) continue
            print "lint-wrappers: " $1 ":" $2 ":" $3 > "/dev/stderr"
            hit[r] = 1
            failed = 1
        }
    }
    END {
        for (r = 1; r <= rules; r++) if (hit[r]) print "lint-wrappers: " fix[r] " Only " wrapper[r] " calls this API." > "/dev/stderr"
        exit failed
    }
' || status=$?
[[ "$status" -le 1 ]] || { echo "lint-wrappers: cannot scan the Swift files" >&2; exit 2; }
exit "$status"
