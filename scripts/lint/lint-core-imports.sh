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
    {
        line = $0
        sub(/^[ \t]*/, "", line)
        while (match(line, /^@[A-Za-z_]+(\([^)]*\))?[ \t]+/)) line = substr(line, RLENGTH + 1)
        if (line !~ /^import[ \t]/) next
        sub(/^import[ \t]+/, "", line)
        if (match(line, /^(typealias|struct|class|enum|protocol|let|var|func)[ \t]+/)) line = substr(line, RLENGTH + 1)
        match(line, /^[A-Za-z_][A-Za-z0-9_]*/)
        module = substr(line, RSTART, RLENGTH)
        if (module in allowed) next
        print "lint-core-imports: " FILENAME ":" FNR ": " $0 > "/dev/stderr"
        failed = 1
    }
    END {
        if (failed) print "lint-core-imports: CielCore imports only Foundation, CoreGraphics, CoreText, CoreServices, Darwin and Glibc. Move the code that needs AppKit or another app module to Sources/Ciel, and pass CielCore plain values." > "/dev/stderr"
        exit failed
    }
' "${files[@]}"
