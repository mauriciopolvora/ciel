#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-wrappers.sh\nFails on each Swift line under Sources that calls a wrapped API outside its wrapper file.\n' >&2; exit 64; }

rules=""
rule() { rules+="$1"$'\t'"$2"$'\t'"$3"$'\n'; }
rule Sources/CielCore/SettingsStore.swift \
    '(?<!\p{XID_Continue})(NSUserDefaults|UserDefaults|CFPreferences\p{XID_Continue}*|AppStorage|NSUbiquitousKeyValueStore)(?!\p{XID_Continue})' \
    'Read and write settings through SettingsStore, and add a SettingsKey there for a new setting.'
rule Sources/CielCore/LaunchEnvironment.swift \
    '(?<!\p{XID_Continue})(getenv|setenv|unsetenv|putenv|environ|_NSGetEnviron)(?!\p{XID_Continue})|[.]environment(?!\p{XID_Continue}|\s*\()' \
    'Read environment variables through LaunchEnvironment, and add an EnvironmentName there for a new variable.'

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

set +e
awk -v emit=1 -f scripts/lint/comment-lines.awk "${files[@]}" | RULES="$rules" perl -CSD -e '
    my @rules = map { [split /\t/] } grep { length } split /\n/, $ENV{RULES};
    my (%hit, $failed);
    while (my $row = <STDIN>) {
        chomp $row;
        my ($file, $line, $code) = $row =~ /^(.*)\t(\d+)\t([^\t]*)$/ or next;
        for my $r (0 .. $#rules) {
            my ($wrapper, $pattern) = @{$rules[$r]};
            next if $file eq $wrapper || $code !~ /$pattern/;
            print STDERR "lint-wrappers: $file:$line:$code\n";
            $hit{$r} = $failed = 1;
        }
    }
    print STDERR "lint-wrappers: $rules[$_][2] Only $rules[$_][0] calls this API.\n" for sort keys %hit;
    exit($failed ? 1 : 0);
'
status=("${PIPESTATUS[@]}")
set -e
[[ "${status[0]}" -eq 0 && "${status[1]}" -le 1 ]] ||
    { echo "lint-wrappers: cannot scan the Swift files (awk exit ${status[0]}, perl exit ${status[1]})" >&2; exit 2; }
exit "${status[1]}"
