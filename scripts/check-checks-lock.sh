#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-checks-lock.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# WARNING: check-fast runs this test inside a check slot, so the test drops that slot and uses slots of its own.
unset CHECKS_LOCK_HELD
export CHECKS_LOCK_DIR="$scratch/locks" CHECKS_LOCK_HOST=test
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

expect 1 "no command" "usage: scripts/checks-lock.sh <command>" "$lock"
expect 3 "the exit code of the command" "" quick sh -c 'exit 3'
# WARNING: the nice of macOS prints its usage when it gets no command, so the test reads the nice level with ps.
want_nice=$(($(ps -o nice= -p $$) + 10))
[[ $want_nice -le 19 ]] || want_nice=19
expect 0 "nice 10 and CHECKS_LOCK_HELD=1" "nice=$want_nice held=1" quick sh -c 'echo "nice=$(ps -o nice= -p $$ | tr -d " ") held=$CHECKS_LOCK_HELD"'
expect 0 "the input of the caller" "refs of the push" quick cat < <(printf 'refs of the push\n')

mkdir "$scratch/no-flock"
for tool in bash env nice sh mkdir hostname; do
    ln -s "$(command -v "$tool")" "$scratch/no-flock/$tool"
done
expect 0 "a host with no flock" "held=1" env PATH="$scratch/no-flock" bash "$lock" sh -c 'echo "held=$CHECKS_LOCK_HELD"'

if command -v flock >/dev/null; then
    if command -v ionice >/dev/null; then
        expect 0 "ionice best-effort 7" "best-effort: prio 7" quick sh -c 'ionice -p $$'
    fi
    mkdir "$scratch/no-ionice"
    for tool in bash env nice sh mkdir hostname flock; do
        ln -s "$(command -v "$tool")" "$scratch/no-ionice/$tool"
    done
    expect 0 "a host with flock and no ionice" "held=1" ${limit[@]+"${limit[@]}"} env PATH="$scratch/no-ionice" bash "$lock" sh -c 'echo "held=$CHECKS_LOCK_HELD"'
    expect 0 "the slot is held while the command runs" "slot held" quick sh -c 'if flock --nonblock "$CHECKS_LOCK_DIR/slot-0" true; then echo slot free; else echo slot held; fi'

    mkdir -p "$CHECKS_LOCK_DIR"
    # WARNING: flock -u frees the slot for every process that has this file open, also the ones that this test starts while it holds the slot.
    exec 9>"$CHECKS_LOCK_DIR/slot-0"
    flock -n 9 || fail "the test could not take slot-0"

    expect 0 "mirage takes the second slot" "ran held=1" env CHECKS_LOCK_HOST=mirage ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran held=$CHECKS_LOCK_HELD'
    expect 0 "CHECKS_LOCK_HELD runs at once" "ran" env CHECKS_LOCK_HELD=1 ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran'

    ${limit[@]+"${limit[@]}"} "$lock" sh -c 'echo ran' >"$scratch/waiter.out" 2>&1 &
    waiter=$!
    for _ in $(seq 100); do
        grep -qs busy "$scratch/waiter.out" && break
        sleep 0.1
    done
    grep -q "all 1 check slots of this host are busy" "$scratch/waiter.out" || fail "a busy slot: no busy line. Output: $(cat "$scratch/waiter.out")"
    ! grep -q '^ran$' "$scratch/waiter.out" || fail "a busy slot: the command ran before the slot was free"
    flock -u 9
    exec 9>&-
    status=0
    wait "$waiter" || status=$?
    [[ $status -eq 0 ]] && grep -q '^ran$' "$scratch/waiter.out" || fail "a busy slot: exit $status after the slot was free. Output: $(cat "$scratch/waiter.out")"

    mkdir -p "$scratch/bad-locks/slot-0"
    output="$(CHECKS_LOCK_DIR="$scratch/bad-locks" quick true 2>&1)" && fail "a slot file that cannot be locked: exit 0"
    [[ "$output" != *busy* ]] || fail "a slot file that cannot be locked: it waited. Output: $output"
else
    echo "check-checks-lock: this host has no flock, so the slot cases did not run."
fi

if [[ "$failures" -gt 0 ]]; then
    printf 'check-checks-lock: %s cases failed\n' "$failures" >&2
    exit 1
fi
