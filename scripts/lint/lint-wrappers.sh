#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -eq 0 ]] || { printf 'Usage: lint-wrappers.sh\nFails on each Swift line under Sources that calls a wrapped API outside its wrapper file.\n' >&2; exit 64; }

rules=""
rule() { rules+="$1"$'\t'"$2"$'\t'"$3"$'\t'"${4:-}"$'\n'; }
rule Sources/CielCore/SettingsStore.swift \
    '(?<!{id})(NSUserDefaults|UserDefaults|CFPreferences{id}*|AppStorage|NSUbiquitousKeyValueStore)(?!{id})' \
    'Read and write settings through SettingsStore, and add a SettingsKey there for a new setting.'
rule Sources/CielCore/LaunchEnvironment.swift \
    '(?<!{id})(getenv|setenv|unsetenv|putenv|environ|_NSGetEnviron)(?!{id})|(?<!{id})(ProcessInfo|Process)\s*(\(\s*\))?\s*[.]\s*environment(?!{id})|(?<!{id})ProcessInfo\s*([.]\s*processInfo(?!{id})|\(\s*\))(?!\s*[.]\s*(?!environment(?!{id})){id})' \
    'Read environment variables through LaunchEnvironment, and add an EnvironmentName there for a new variable.'
rule Sources/CielCore/Now.swift \
    '(?<!{id})(Date\s*([.]\s*init\s*)?\(\s*\)|Date\s*[.]\s*(now|timeIntervalSinceReferenceDate)|(ContinuousClock|SuspendingClock)\s*(\(\s*\)|([.]\s*Instant\s*)?[.]\s*now)|(DispatchTime|DispatchWallTime)\s*[.]\s*now|CFAbsoluteTimeGetCurrent|mach_absolute_time|mach_continuous_time|clock_gettime_nsec_np|gettimeofday)(?!{id})|[.]\s*(systemUptime|timeIntervalSinceNow)(?!{id})|(?<!{id})clock_gettime\s*\((?!\s*(\(\s*)*((Darwin|Glibc)\s*[.]\s*)?CLOCK_(PROCESS|THREAD)_CPUTIME_ID(?!{id})\s*(\)\s*)*,)|(?<!{id})(Date|DispatchTime|DispatchWallTime|(ContinuousClock|SuspendingClock)\s*[.]\s*Instant)\s*[?!]?\s*=\s*(\(\s*)*[.]\s*now(?!{id})|(?<!{id})Date\s*[?!]?\s*=\s*(\(\s*)*[.]\s*init\s*\(\s*\)|(?<!{id})(?<![)\]?!>])[.]\s*now\s*(\(\s*\)\s*)?(\)\s*)*as\s*[?!]?\s*(Date|DispatchTime|DispatchWallTime|(ContinuousClock|SuspendingClock)\s*[.]\s*Instant)(?!{id})|(?<!{id})duration\s*\(\s*to\s*:\s*[.]\s*now(?!{id})' \
    'Read the clock through Now.'
rule Sources/CielCore/Now.swift \
    '(?<!{id})((let|var)\s+(systemUptime|timeIntervalSinceNow)(?!{id})(*SKIP)(*FAIL)|(systemUptime|timeIntervalSinceNow)(?!{id}))' \
    'Read the clock through Now.' \
    '(?<!{id})extension\s+(Foundation\s*[.]\s*)?(NS)?(Date|ProcessInfo)(?!{id})'
rule Sources/Ciel/Diagnostics/InteractionTiming.swift \
    '(?<!{id})CACurrentMediaTime(?!{id})' \
    'Read the clock through Now. CACurrentMediaTime is only for the CADisplayLink timebase of InteractionTiming.'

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
    for my $rule (@rules) { defined && s/\{id\}/$swift_name_char/g for @$rule[1, 3] }
    my (%hit, %extends, $failed, @chain);
    my $flush = sub {
        return unless @chain;
        my $text = join "", map { $_->[3] } @chain;
        my %reported;
        for my $r (0 .. $#rules) {
            my ($wrapper, $pattern, $message, $guard) = @{$rules[$r]};
            next if $chain[0][0] eq $wrapper;
            if (defined $guard) {
                $extends{$chain[0][0]}{$r} ||= $text =~ /$guard/;
                next unless $extends{$chain[0][0]}{$r};
            }
            while ($text =~ /$pattern/g) {
                my ($at, $segment) = ($-[0], 0);
                $at -= length $chain[$segment++][3] while $segment < $#chain && $at >= length $chain[$segment][3];
                $hit{"$message Only $wrapper calls this API."} = $failed = 1;
                next if $reported{$segment}++;
                my ($file, $line, $code) = @{$chain[$segment]};
                print STDERR "lint-wrappers: $file:$line:$code\n";
            }
        }
        @chain = ();
    };
    while (my $row = <STDIN>) {
        chomp $row;
        my ($file, $line, $code) = $row =~ /^(.*)\t(\d+)\t([^\t]*)$/ or next;
        (my $plain = $code) =~ s{($swift_name_char?)`([^`]*)`}{my ($before, $name) = ($1, $2); $before . ($before eq "" ? "" : " ") . ($name =~ /\A$swift_name_char+\z/ ? $name : " _ ")}ge;
        $plain =~ tr/`/ /;
        next if @chain && $chain[0][0] eq $file && $plain =~ /\A\s*\z/;
        if (@chain && $chain[0][0] eq $file && ($plain =~ /\A\s*[.)]/ || $chain[-1][3] =~ /[(]\s*\z/)) {
            $chain[-1][3] =~ s/\s+\z//;
            $plain =~ s/\A\s+//;
        } else {
            $flush->();
        }
        push @chain, [$file, $line, $code, $plain];
    }
    $flush->();
    print STDERR "lint-wrappers: $_\n" for sort keys %hit;
    exit($failed ? 1 : 0);
'
status=("${PIPESTATUS[@]}")
set -e
[[ "${status[0]}" -eq 0 && "${status[1]}" -le 1 ]] ||
    { echo "lint-wrappers: cannot scan the Swift files (awk exit ${status[0]}, perl exit ${status[1]})" >&2; exit 2; }
exit "${status[1]}"
