#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-wrappers.sh\nFails on each Swift line under Sources that calls a wrapped API outside its wrapper file.\n' >&2; exit 64; }

rules=""
rule() { rules+="$1"$'\t'"$2"$'\t'"$3"$'\n'; }
rule Sources/CielCore/SettingsStore.swift \
    '(?<!{id})(NSUserDefaults|UserDefaults|CFPreferences{id}*|AppStorage|NSUbiquitousKeyValueStore)(?!{id})' \
    'Read and write settings through SettingsStore, and add a SettingsKey there for a new setting.'
rule Sources/CielCore/LaunchEnvironment.swift \
    '(?<!{id})(getenv|setenv|unsetenv|putenv|environ|_NSGetEnviron)(?!{id})|(?<!{id})(processInfo|ProcessInfo|Process)\s*(\(\s*\))?\s*[.]\s*environment(?!{id})' \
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
    my $swift_name_char = q{[^\s\x00-\x2F\x3A-\x40\x5B-\x5E\x60\x7B-\x7F\x{A1}-\x{A7}\x{A9}\x{AB}\x{AC}\x{AE}\x{B0}\x{B1}\x{B6}\x{BB}\x{BF}\x{D7}\x{F7}\x{2016}\x{2017}\x{2020}-\x{2027}\x{2030}-\x{203E}\x{2041}-\x{2053}\x{2055}-\x{205E}\x{2190}-\x{23FF}\x{2500}-\x{2775}\x{2794}-\x{2BFF}\x{2E00}-\x{2E7F}\x{3001}-\x{3003}\x{3008}-\x{3020}\x{3030}]};
    my @rules = map { [split /\t/] } grep { length } split /\n/, $ENV{RULES};
    $_->[1] =~ s/\{id\}/$swift_name_char/g for @rules;
    my (%hit, $failed);
    while (my $row = <STDIN>) {
        chomp $row;
        my ($file, $line, $code) = $row =~ /^(.*)\t(\d+)\t([^\t]*)$/ or next;
        (my $plain = $code) =~ tr/`//d;
        for my $r (0 .. $#rules) {
            my ($wrapper, $pattern) = @{$rules[$r]};
            next if $file eq $wrapper || $plain !~ /$pattern/;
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
