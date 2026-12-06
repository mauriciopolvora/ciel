#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-sleeps.sh\nFails when a Swift test file has a different count of fixed sleeps than scripts/lint/sleep-baseline.txt.\n' >&2; exit 64; }
baseline=scripts/lint/sleep-baseline.txt waits=Tests/CielAppTests/Support/WaitUntil.swift
sleeps='\b(Task|Thread)\s*\.\s*sleep\b|\busleep\s*\('
listed="$(git ls-files -z -- 'Tests/*.swift' | tr '\0' '\n')" || { echo "lint-sleeps: git ls-files failed" >&2; exit 2; }
counts=""
while IFS= read -r file; do
    [[ -n "$file" && -e "$file" && "$file" != "$waits" ]] || continue
    found=$(SLEEPS="$sleeps" perl -0777 -ne 'my $n = () = /$ENV{SLEEPS}/g; print $n' -- "$file") || { echo "lint-sleeps: cannot read $file" >&2; exit 2; }
    [[ $found -eq 0 ]] || counts+="$found|$file"$'\n'
done <<<"$listed"
[[ -r "$baseline" ]] || { echo "lint-sleeps: cannot read $baseline" >&2; exit 2; }
want=$(grep -v -e '^#' -e '^$' "$baseline" | sort -t'|' -k2) || true
have=$(printf '%s' "$counts" | sort -t'|' -k2)
[[ "$want" != "$have" ]] || exit 0
printf 'lint-sleeps: the fixed sleeps in the tests differ from %s:\n' "$baseline" >&2
diff <(printf '%s\n' "$want") <(printf '%s\n' "$have") | grep '^[<>]' | sed -e 's/^</  baseline:/' -e 's/^>/  now:     /' >&2 || true
printf 'A fixed sleep bets that the work ends in time, but every main actor test shares one busy main thread (#65). Wait for the event with waitUntil or waitFor from %s. When you removed a sleep, lower its count in %s.\n' "$waits" "$baseline" >&2
exit 1
