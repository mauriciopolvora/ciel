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

RULES="$rules" awk '
    BEGIN {
        count = split(ENVIRON["RULES"], lines, "\n")
        for (r = 1; r <= count; r++) {
            if (lines[r] == "") continue
            split(lines[r], fields, "\t")
            rules++
            wrapper[rules] = fields[1]; pattern[rules] = fields[2]; fix[rules] = fields[3]
        }
    }
    FNR == 1 { block = 0; ender = "" }
    {
        code = ""
        n = length($0)
        for (i = 1; i <= n; i++) {
            two = substr($0, i, 2)
            if (block > 0) {
                if (two == "*/") { block--; i++; if (block == 0) code = code " " } else if (two == "/*") { block++; i++ }
            } else if (ender != "") {
                if (substr($0, i, length(ender)) == ender) { i += length(ender) - 1; ender = ""; code = code " " }
                else if (substr($0, i, 1) == "\\" && ender == "\"\"\"") i++
            } else if (two == "//") {
                break
            } else if (two == "/*") {
                block = 1; i++
            } else if (match(substr($0, i), /^#*"/)) {
                hashes = substr($0, i, RLENGTH - 1)
                i += RLENGTH - 1
                if (substr($0, i, 3) == "\"\"\"") {
                    ender = "\"\"\"" hashes; i += 2
                } else if (hashes == "") {
                    for (i++; i <= n && substr($0, i, 1) != "\""; i++) if (substr($0, i, 1) == "\\") i++
                    code = code " "
                } else {
                    k = index(substr($0, i + 1), "\"" hashes)
                    i = k ? i + k + length(hashes) : n
                    code = code " "
                }
            } else {
                code = code substr($0, i, 1)
            }
        }
        for (r = 1; r <= rules; r++) {
            if (FILENAME == wrapper[r] || code !~ pattern[r]) continue
            print "lint-wrappers: " FILENAME ":" FNR ": " $0 > "/dev/stderr"
            hit[r] = 1
            failed = 1
        }
    }
    END {
        for (r = 1; r <= rules; r++) if (hit[r]) print "lint-wrappers: " fix[r] " Only " wrapper[r] " calls this API." > "/dev/stderr"
        exit failed
    }
' "${files[@]}"
