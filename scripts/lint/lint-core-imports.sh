#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-core-imports.sh\nFails on each import in Sources/CielCore of a module outside Foundation, CoreGraphics, CoreText, CoreServices, Darwin and Glibc.\n' >&2; exit 64; }

listed="$(git ls-files -z -- 'Sources/CielCore/*.swift' | tr '\0' '\n')" ||
    { echo "lint-core-imports: git ls-files failed" >&2; exit 2; }
files=()
while IFS= read -r file; do
    [[ -n "$file" && -e "$file" ]] && files+=("$file")
done <<<"$listed"
[[ ${#files[@]} -gt 0 ]] || { echo "lint-core-imports: found no Swift files under Sources/CielCore" >&2; exit 2; }
for file in "${files[@]}"; do
    [[ -r "$file" ]] || { echo "lint-core-imports: cannot read $file" >&2; exit 2; }
done

awk '
    BEGIN { split("Foundation CoreGraphics CoreText CoreServices Darwin Glibc", names, " "); for (i in names) allowed[names[i]] = 1 }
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
        count = split(code, statements, ";")
        for (s = 1; s <= count; s++) {
            line = statements[s]
            sub(/^[ \t]*/, "", line)
            while (match(line, /^(@[A-Za-z_]+(\([^)]*\))?|public|internal|private|fileprivate|package|open)[ \t]+/)) line = substr(line, RLENGTH + 1)
            if (line !~ /^import[ \t]/) continue
            sub(/^import[ \t]+/, "", line)
            if (match(line, /^(typealias|struct|class|enum|protocol|let|var|func)[ \t]+/)) line = substr(line, RLENGTH + 1)
            match(line, /^[A-Za-z_][A-Za-z0-9_]*/)
            module = substr(line, RSTART, RLENGTH)
            if (module in allowed) continue
            print "lint-core-imports: " FILENAME ":" FNR ": " $0 > "/dev/stderr"
            failed = 1
        }
    }
    END {
        if (failed) print "lint-core-imports: CielCore imports only Foundation, CoreGraphics, CoreText, CoreServices, Darwin and Glibc. Move the code that needs AppKit or another app module to Sources/Ciel, and pass CielCore plain values." > "/dev/stderr"
        exit failed
    }
' "${files[@]}"
