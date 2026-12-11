#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-checks-lock.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# WARNING: the caller can hold a check slot or set other CHECKS_LOCK_ variables, so the test drops them all and uses slots of its own.
for name in ${!CHECKS_LOCK_@}; do
    unset "$name"
done
make_proc() {
    local dir="$scratch/proc-$1"
    mkdir -p "$dir/pressure"
    printf 'MemTotal:       32768000 kB\nMemAvailable:   %s kB\n' "$2" >"$dir/meminfo"
    printf '%s 0.40 0.30 1/120 1234\n' "$3" >"$dir/loadavg"
    printf 'some avg10=%s avg60=1.00 avg300=1.00 total=100\n' "$4" >"$dir/pressure/cpu"
    printf 'some avg10=%s avg60=0.10 avg300=0.10 total=100\n' "$5" >"$dir/pressure/memory"
    printf '%s\n' "$dir"
}
# WARNING: the memory and load of this host change from run to run, so each case reads a fake /proc that is healthy unless the case changes it.
export CHECKS_LOCK_DIR="$scratch/locks" CHECKS_LOCK_SLOTS=1 CHECKS_LOCK_POLL_INTERVAL=0.2
CHECKS_LOCK_PROC_DIR="$(make_proc ok 24576000 0.50 1.25 0.10)"
export CHECKS_LOCK_PROC_DIR
lock="$PWD/scripts/checks-lock.sh"
failures=0
fail() {
    printf 'FAIL %s\n' "$1"
    failures=$((failures + 1))
}
expect() {
    local want="$1" name="$2" text="$3" output status=0
    shift 3
    output="$("$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        fail "$name: exit $status, expected $want with \"$text\". Output:
$output"
    fi
}
# WARNING: a busy slot makes the script wait with no end, so each run that can wait has a hard timeout. macOS has no timeout and no flock, so there a run cannot wait.
limit=()
if command -v timeout >/dev/null; then
    limit=(timeout 30)
fi
quick() {
    ${limit[@]+"${limit[@]}"} "$lock" "$@"
}
wait_for() {
    for _ in $(seq 100); do
        grep -qsE "$2" "$1" && return 0
        sleep 0.1
    done
    return 1
}
# WARNING: the case writes a healthy value into the fake /proc only after the waiting line, so the line proves that the gate held the command back. The line is an extended regex.
gated() {
    local name="$1" proc="$2" file="$3" healthy="$4" want="$5" out="$scratch/$1.out" waiter status=0
    env CHECKS_LOCK_DIR="$scratch/locks-$name" CHECKS_LOCK_PROC_DIR="$proc" CHECKS_LOCK_SLOTS=2 "${@:6}" ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran' >"$out" 2>&1 &
    waiter=$!
    wait_for "$out" "$want" || fail "$name: no line \"$want\". Output: $(cat "$out")"
    ! grep -q '^ran$' "$out" || fail "$name: the command ran before the gate opened"
    printf '%s' "$healthy" >"$proc/$file"
    wait "$waiter" || status=$?
    [[ $status -eq 0 ]] && grep -q 'admitted after' "$out" && grep -q '^ran$' "$out" || fail "$name: exit $status after the gate opened. Output: $(cat "$out")"
}
# WARNING: a busy host can start one caller late, so each caller holds its slot until the test sees the first wave, and every wait has a limit.
concurrent() {
    local name="$1" callers="$2" slots="$3" state="$scratch/state-$1" i status have want waiters=()
    want=$((callers < slots ? callers : slots))
    mkdir -p "$state"
    for ((i = 0; i < callers; i++)); do
        env CHECKS_LOCK_DIR="$scratch/locks-$name" CHECKS_LOCK_SLOTS="$slots" CHECKS_LOCK_POLL_INTERVAL=0.05 ${limit[@]+"${limit[@]}"} "$lock" \
            bash -c 'touch "$2/active-$1"; echo "$1" >>"$2/ran"; for _ in $(seq 200); do [ -e "$2/release" ] && break; sleep 0.05; done; rm -f "$2/active-$1"' worker "$i" "$state" >"$state/out-$i" 2>&1 &
        waiters+=($!)
    done
    for _ in $(seq 200); do
        [[ $(find "$state" -name 'active-*' | wc -l) -ge $want ]] && break
        sleep 0.05
    done
    # WARNING: a lock that admits too many callers lets one more in during this pause.
    sleep 0.5
    have=$(find "$state" -name 'active-*' | wc -l | tr -d ' ')
    [[ $have -eq $want ]] || fail "$name: $callers callers on $slots slots ran $have at once, expected $want"
    touch "$state/release"
    for i in "${!waiters[@]}"; do
        status=0
        wait "${waiters[$i]}" || status=$?
        [[ $status -eq 0 ]] || fail "$name: caller $i exit $status. Output: $(cat "$state/out-$i")"
    done
    [[ $(wc -l <"$state/ran") -eq $callers ]] || fail "$name: $(wc -l <"$state/ran") of $callers callers ran"
}

expect 1 "no command" "usage: scripts/checks-lock.sh <command>" "$lock"
for name in CHECKS_LOCK_SLOTS CHECKS_LOCK_MIN_MEM_MB CHECKS_LOCK_MAX_MEM_PSI CHECKS_LOCK_MAX_CPU_PSI CHECKS_LOCK_MAX_LOAD CHECKS_LOCK_MAX_WAIT CHECKS_LOCK_PROC_DIR; do
    expect 1 "the usage names $name" "$name" "$lock"
done
expect 3 "the exit code of the command" "" quick sh -c 'exit 3'
# WARNING: the nice of macOS prints its usage when it gets no command, so the test reads the nice level with ps.
want_nice=$(($(ps -o nice= -p $$) + 10))
[[ $want_nice -le 19 ]] || want_nice=19
expect 0 "nice 10 and CHECKS_LOCK_HELD=1" "nice=$want_nice held=1" quick sh -c 'echo "nice=$(ps -o nice= -p $$ | tr -d " ") held=$CHECKS_LOCK_HELD"'
expect 0 "the input of the caller" "refs of the push" quick cat < <(printf 'refs of the push\n')

mkdir "$scratch/no-flock"
for tool in bash env nice sh; do
    ln -s "$(command -v "$tool")" "$scratch/no-flock/$tool"
done
expect 0 "a host with no flock" "held=1" env PATH="$scratch/no-flock" bash "$lock" sh -c 'echo "held=$CHECKS_LOCK_HELD"'

if command -v flock >/dev/null; then
    # WARNING: each run waits 12 seconds, so the runs start here and the test reads them at the end of the flock cases.
    log_waiters=()
    for value in 08 010 0; do
        env CHECKS_LOCK_DIR="$scratch/locks-decimal-log" CHECKS_LOCK_PROC_DIR="$(make_proc "decimal-log-$value" 24576000 0.50 1.00 42.50)" CHECKS_LOCK_LOG_INTERVAL="$value" CHECKS_LOCK_MAX_WAIT=12 CHECKS_LOCK_POLL_INTERVAL=0.05 ${limit[@]+"${limit[@]}"} "$lock" true >"$scratch/decimal-log-$value.out" 2>&1 &
        log_waiters+=($!)
    done
    if command -v ionice >/dev/null; then
        expect 0 "ionice best-effort 7" "best-effort: prio 7" quick sh -c 'ionice -p $$'
    fi
    mkdir "$scratch/no-ionice"
    for tool in bash env nice sh mkdir flock awk; do
        ln -s "$(command -v "$tool")" "$scratch/no-ionice/$tool"
    done
    expect 0 "a host with flock and no ionice" "held=1" ${limit[@]+"${limit[@]}"} env PATH="$scratch/no-ionice" bash "$lock" sh -c 'echo "held=$CHECKS_LOCK_HELD"'
    expect 0 "the slot is held while the command runs" "slot held" quick sh -c 'if flock --nonblock "$CHECKS_LOCK_DIR/slot-0" true; then echo slot free; else echo slot held; fi'
    expect 0 "CHECKS_LOCK_SLOT and CHECKS_LOCK_SLOTS_TOTAL" "slot=1/1" quick sh -c 'echo slot=$CHECKS_LOCK_SLOT/$CHECKS_LOCK_SLOTS_TOTAL'

    for pair in 1:1 2:1 3:1 4:2 8:4 16:8 32:16; do
        expect 0 "nproc ${pair%:*} gives ${pair#*:} slots" "slots=${pair#*:}." env CHECKS_LOCK_SLOTS= CHECKS_LOCK_NPROC="${pair%:*}" ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    done
    expect 0 "CHECKS_LOCK_SLOTS below the default" "slots=3." env CHECKS_LOCK_NPROC=32 CHECKS_LOCK_SLOTS=3 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    expect 0 "CHECKS_LOCK_SLOTS above the default" "slots=5." env CHECKS_LOCK_NPROC=2 CHECKS_LOCK_SLOTS=5 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    expect 1 "CHECKS_LOCK_SLOTS=0" "invalid CHECKS_LOCK_SLOTS='0' (expected integer >= 1)" env CHECKS_LOCK_SLOTS=0 "$lock" true
    # WARNING: bash arithmetic reads a leading 0 as octal, so each env int must give 08 as 8, 010 as 10 and 0 as 0.
    expect 0 "CHECKS_LOCK_NPROC=08 is 8" "slots=4." env CHECKS_LOCK_SLOTS= CHECKS_LOCK_NPROC=08 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    expect 0 "CHECKS_LOCK_NPROC=010 is 10" "slots=5." env CHECKS_LOCK_SLOTS= CHECKS_LOCK_NPROC=010 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    expect 1 "CHECKS_LOCK_NPROC=0" "invalid CHECKS_LOCK_NPROC='0' (expected integer >= 1)" env CHECKS_LOCK_NPROC=0 "$lock" true
    expect 0 "CHECKS_LOCK_SLOTS=08 is 8" "slots=8." env CHECKS_LOCK_SLOTS=08 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    expect 0 "CHECKS_LOCK_SLOTS=010 is 10" "slots=10." env CHECKS_LOCK_SLOTS=010 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo slots=$CHECKS_LOCK_SLOTS_TOTAL.'
    mem_9mb="$(make_proc decimal-mem 9216 0.50 1.00 0.10)"
    for value in 08 0; do
        expect 0 "CHECKS_LOCK_MIN_MEM_MB=$value admits 9 MB" "ran" env CHECKS_LOCK_DIR="$scratch/locks-decimal-mem" CHECKS_LOCK_PROC_DIR="$mem_9mb" CHECKS_LOCK_MIN_MEM_MB="$value" CHECKS_LOCK_MAX_WAIT=1 ${limit[@]+"${limit[@]}"} "$lock" echo ran
    done
    expect 124 "CHECKS_LOCK_MIN_MEM_MB=010 is 10 MB" "MemAvailable 9 MB is below 10 MB reserve" env CHECKS_LOCK_DIR="$scratch/locks-decimal-mem" CHECKS_LOCK_PROC_DIR="$mem_9mb" CHECKS_LOCK_MIN_MEM_MB=010 CHECKS_LOCK_MAX_WAIT=1 ${limit[@]+"${limit[@]}"} "$lock" echo ran
    max_int=9223372036854775807
    for value in "$max_int" "000$max_int"; do
        expect 0 "CHECKS_LOCK_LOG_INTERVAL=$value is int64 max" "ran" env CHECKS_LOCK_LOG_INTERVAL="$value" ${limit[@]+"${limit[@]}"} "$lock" echo ran
    done
    expect 1 "CHECKS_LOCK_LOG_INTERVAL above int64 max" "invalid CHECKS_LOCK_LOG_INTERVAL='9223372036854775808' (expected integer <= 9223372036854775807)" env CHECKS_LOCK_LOG_INTERVAL=9223372036854775808 "$lock" true
    expect 1 "CHECKS_LOCK_SLOTS=abc" "invalid CHECKS_LOCK_SLOTS='abc'" env CHECKS_LOCK_SLOTS=abc "$lock" true

    mkdir -p "$CHECKS_LOCK_DIR"
    # WARNING: flock -u frees the slot for every process that has this file open, also the ones that this test starts while it holds the slot.
    exec 9>"$CHECKS_LOCK_DIR/slot-0"
    flock -n 9 || fail "the test could not take slot-0"

    expect 0 "nproc 4 takes the second slot" "ran slot=2/2 held=1" env CHECKS_LOCK_SLOTS= CHECKS_LOCK_NPROC=4 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran slot=$CHECKS_LOCK_SLOT/$CHECKS_LOCK_SLOTS_TOTAL held=$CHECKS_LOCK_HELD'
    output="$(env CHECKS_LOCK_SLOTS= CHECKS_LOCK_NPROC=4 ${limit[@]+"${limit[@]}"} "$lock" true 2>&1)"
    [[ "$output" != *waiting* ]] || fail "nproc 4 takes the second slot: it waited. Output: $output"
    expect 0 "CHECKS_LOCK_HELD runs at once" "ran" env CHECKS_LOCK_HELD=1 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran'

    ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran' >"$scratch/waiter.out" 2>&1 &
    waiter=$!
    for _ in $(seq 100); do
        grep -qs busy "$scratch/waiter.out" && break
        sleep 0.1
    done
    grep -q "waiting (slots): all 1 check slots are busy" "$scratch/waiter.out" || fail "a busy slot: no busy line. Output: $(cat "$scratch/waiter.out")"
    ! grep -q '^ran$' "$scratch/waiter.out" || fail "a busy slot: the command ran before the slot was free"
    flock -u 9
    exec 9>&-
    status=0
    wait "$waiter" || status=$?
    [[ $status -eq 0 ]] && grep -q '^ran$' "$scratch/waiter.out" && grep -q 'admitted after' "$scratch/waiter.out" || fail "a busy slot: exit $status after the slot was free. Output: $(cat "$scratch/waiter.out")"

    mkdir -p "$scratch/locks-timeout"
    exec 8>"$scratch/locks-timeout/slot-0"
    flock -n 8 || fail "the test could not take slot-0 of locks-timeout"
    started=$(perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1000')
    expect 124 "a slot that stays busy past CHECKS_LOCK_MAX_WAIT" "timed out after 1s waiting (slots)" env CHECKS_LOCK_DIR="$scratch/locks-timeout" CHECKS_LOCK_MAX_WAIT=1 CHECKS_LOCK_POLL_INTERVAL=5 ${limit[@]+"${limit[@]}"} "$lock" true
    elapsed=$(($(perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1000') - started))
    [[ $elapsed -ge 1000 ]] || fail "a slot that stays busy: the wait ended after $elapsed ms, before CHECKS_LOCK_MAX_WAIT"
    [[ $elapsed -le 3000 ]] || fail "a slot that stays busy: the poll sleep ran past CHECKS_LOCK_MAX_WAIT, $elapsed ms"
    expect 124 "CHECKS_LOCK_MAX_WAIT=01 is 1 second, not octal" "timed out after 1s waiting (slots)" env CHECKS_LOCK_DIR="$scratch/locks-timeout" CHECKS_LOCK_MAX_WAIT=01 ${limit[@]+"${limit[@]}"} "$lock" echo ran
    expect 124 "CHECKS_LOCK_MAX_WAIT=08 does not stop the wait loop" "timed out after 8s waiting (slots)" env CHECKS_LOCK_DIR="$scratch/locks-timeout" CHECKS_LOCK_MAX_WAIT=08 CHECKS_LOCK_POLL_INTERVAL=1 ${limit[@]+"${limit[@]}"} "$lock" echo ran
    # WARNING: the slot frees in the middle of the last poll sleep, so only the check at the deadline can admit the command.
    ${limit[@]+"${limit[@]}"} env CHECKS_LOCK_DIR="$scratch/locks-timeout" CHECKS_LOCK_MAX_WAIT=1 CHECKS_LOCK_POLL_INTERVAL=5 "$lock" echo ran >"$scratch/deadline.out" 2>&1 &
    waiter=$!
    sleep 0.5
    flock -u 8
    exec 8>&-
    status=0
    wait "$waiter" || status=$?
    [[ $status -eq 0 ]] && grep -q '^ran$' "$scratch/deadline.out" || fail "a slot that frees before the deadline: exit $status. Output: $(cat "$scratch/deadline.out")"

    gated memory "$(make_proc low-mem 512000 0.50 1.00 0.10)" meminfo $'MemTotal:       32768000 kB\nMemAvailable:   8192000 kB\n' "waiting \(memory\): MemAvailable 500 MB is below 2048 MB reserve"
    expect 0 "CHECKS_LOCK_MIN_MEM_MB lowers the memory reserve" "ok" env CHECKS_LOCK_PROC_DIR="$(make_proc low-mem-override 512000 0.50 1.00 0.10)" CHECKS_LOCK_MIN_MEM_MB=256 ${limit[@]+"${limit[@]}"} "$lock" echo ok
    output="$(env CHECKS_LOCK_PROC_DIR="$(make_proc mem-psi 24576000 0.50 1.00 42.50)" CHECKS_LOCK_MAX_WAIT=1 ${limit[@]+"${limit[@]}"} "$lock" true 2>&1)" && status=0 || status=$?
    [[ $status -eq 124 && "$output" == *"waiting (memory): memory PSI some avg10=42.50 >= 25"* && "$output" == *"timed out after 1s waiting (memory)"* ]] || fail "memory PSI: exit $status, expected 124 after a memory wait. Output: $output"
    gated decimal-wait-08 "$(make_proc decimal-wait-08 24576000 0.50 1.00 42.50)" pressure/memory $'some avg10=0.10 avg60=0.10 avg300=0.10 total=100\n' "\(waited [0-9]+s/8s\)\." CHECKS_LOCK_MAX_WAIT=08
    gated decimal-wait-010 "$(make_proc decimal-wait-010 24576000 0.50 1.00 42.50)" pressure/memory $'some avg10=0.10 avg60=0.10 avg300=0.10 total=100\n' "\(waited [0-9]+s/10s\)\." CHECKS_LOCK_MAX_WAIT=010
    gated decimal-wait-0 "$(make_proc decimal-wait-0 24576000 0.50 1.00 42.50)" pressure/memory $'some avg10=0.10 avg60=0.10 avg300=0.10 total=100\n' "\(waited [0-9]+s\)\." CHECKS_LOCK_MAX_WAIT=0
    gated cpu "$(make_proc cpu-psi 24576000 0.50 91.25 0.10)" pressure/cpu $'some avg10=12.00 avg60=10.00 avg300=5.00 total=100\n' "waiting \(load\): cpu PSI some avg10=91\.25 >= 80"
    output="$(env CHECKS_LOCK_PROC_DIR="$(make_proc high-load 24576000 14.50 1.00 0.10)" CHECKS_LOCK_NPROC=4 CHECKS_LOCK_MAX_WAIT=1 ${limit[@]+"${limit[@]}"} "$lock" true 2>&1)" && status=0 || status=$?
    [[ $status -eq 124 && "$output" == *"waiting (load): 1m loadavg 14.50 >= 12"* && "$output" == *"timed out after 1s waiting (load)"* ]] || fail "load average: exit $status, expected 124 after a load wait. Output: $output"
    expect 0 "CHECKS_LOCK_MAX_LOAD raises the load limit" "ok" env CHECKS_LOCK_PROC_DIR="$scratch/proc-high-load" CHECKS_LOCK_NPROC=4 CHECKS_LOCK_MAX_LOAD=20 ${limit[@]+"${limit[@]}"} "$lock" echo ok
    mkdir "$scratch/proc-empty"
    expect 0 "a /proc with no meminfo, loadavg or pressure files" "ok" env CHECKS_LOCK_PROC_DIR="$scratch/proc-empty" ${limit[@]+"${limit[@]}"} "$lock" echo ok
    concurrent capped 5 3
    concurrent uncapped 2 4

    mkdir -p "$scratch/bad-locks/slot-0"
    output="$(CHECKS_LOCK_DIR="$scratch/bad-locks" quick true 2>&1)" && fail "a slot file that cannot be locked: exit 0"
    [[ "$output" != *busy* ]] || fail "a slot file that cannot be locked: it waited. Output: $output"

    # WARNING: each value logs the wait again after its interval, so 08 gives one gap of at least 8 seconds, 010 one gap of at least 10 (octal would give 8) and 0 no repeat line. A late poll makes a gap longer, so the test has no upper bound.
    i=0
    for pair in 08:8 010:10 0:; do
        value=${pair%%:*} out="$scratch/decimal-log-${pair%%:*}.out" status=0
        wait "${log_waiters[$i]}" || status=$?
        i=$((i + 1))
        waits=($(sed -nE 's/^checks-lock: waiting .*\(waited ([0-9]+)s\/.*/\1/p' "$out"))
        gaps=""
        for ((j = 1; j < ${#waits[@]}; j++)); do
            gaps+="${gaps:+ }$((waits[j] - waits[j - 1]))"
        done
        want=${pair#*:}
        if [[ -z $want ]]; then
            [[ -z $gaps ]] && ok=1 || ok=
        else
            [[ $gaps =~ ^[0-9]+$ && $gaps -ge $want ]] && ok=1 || ok=
        fi
        [[ $status -eq 124 && -n $ok ]] || fail "CHECKS_LOCK_LOG_INTERVAL=$value: exit $status and gaps \"$gaps\", expected 124 and one gap >= \"$want\" (none for 0). Output: $(cat "$out")"
    done
else
    echo "check-checks-lock: this host has no flock, so the slot cases did not run."
fi

if [[ "$failures" -gt 0 ]]; then
    printf 'check-checks-lock: %s cases failed\n' "$failures" >&2
    exit 1
fi
