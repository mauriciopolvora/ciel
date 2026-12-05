#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-concurrency.sh\nFails when Package.swift leaves Swift 6 strict concurrency, and when a Swift file has a different count of concurrency escapes than scripts/lint/concurrency-baseline.txt.\n' >&2; exit 64; }
baseline=scripts/lint/concurrency-baseline.txt escapes='@unchecked|nonisolated\s*\(\s*unsafe|@preconcurrency|@_unsafeInheritExecutor'
status=0
grep -qF 'swiftLanguageModes: [.v6]' Package.swift && ! grep -nE 'unsafeFlags|swiftLanguageMode\(|strict-concurrency|\.v5' Package.swift >&2 || {
    printf 'lint-concurrency: Package.swift must keep swiftLanguageModes: [.v6] and no unsafeFlags, per-target language mode or strict-concurrency flag. Fix the data race that the compiler names: keep AppKit state on the main actor, blocking work on its worker executor, and pass immutable values across.\n' >&2
    status=1
}
listed="$(git ls-files -z -- 'Sources/*.swift' 'Tests/*.swift' | tr '\0' '\n')" || { echo "lint-concurrency: git ls-files failed" >&2; exit 2; }
counts=""
while IFS= read -r file; do
    [[ -n "$file" && -e "$file" ]] || continue
    # WARNING: Swift lets an escape span lines, so perl reads the whole file and counts each match.
    found=$(ESCAPES="$escapes" perl -0777 -ne 'my $n = () = /$ENV{ESCAPES}/g; print $n' -- "$file") || { echo "lint-concurrency: cannot read $file" >&2; exit 2; }
    [[ $found -eq 0 ]] || counts+="$found|$file"$'\n'
done <<<"$listed"
[[ -r "$baseline" ]] || { echo "lint-concurrency: cannot read $baseline" >&2; exit 2; }
want=$(grep -v -e '^#' -e '^$' "$baseline" | sort -t'|' -k2) || true
have=$(printf '%s' "$counts" | sort -t'|' -k2)
if [[ "$want" != "$have" ]]; then
    printf 'lint-concurrency: the concurrency escapes (%s) differ from %s:\n' "${escapes//\\/}" "$baseline" >&2
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$have") | grep '^[<>]' | sed -e 's/^</  baseline:/' -e 's/^>/  now:     /' >&2 || true
    printf 'A new escape hides a data race from the compiler. Fix the race with an actor, a Sendable value or a main actor hop. When you removed an escape, lower its count in %s.\n' "$baseline" >&2
    status=1
fi
exit "$status"
