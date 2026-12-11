#!/usr/bin/env bash
set -euo pipefail

usage="usage: scripts/checks-lock.sh <command> [args...]
Runs the command at low priority (nice 10, and ionice best-effort 7 where ionice exists) after load-aware admission.
A host with no flock (macOS) has no slots and no gates, and runs the command at once with nice 10.
All repos and worktrees on the host share the slot directory. No hostname special cases apply.

Admission gates (checked before taking a slot):
  memory: MemAvailable >= CHECKS_LOCK_MIN_MEM_MB and /proc/pressure/memory some avg10 < CHECKS_LOCK_MAX_MEM_PSI.
  load:   /proc/pressure/cpu some avg10 < CHECKS_LOCK_MAX_CPU_PSI and 1m /proc/loadavg < CHECKS_LOCK_MAX_LOAD.
  slots:  one free flock slot in 0..slots-1, where slots defaults to max(1, nproc / 2).

Environment overrides:
  CHECKS_LOCK_SLOTS          Max concurrent slots (default: max(1, nproc / 2); integer >= 1).
  CHECKS_LOCK_MIN_MEM_MB     Minimum MemAvailable in MB to admit (default: 2048; 0 disables).
  CHECKS_LOCK_MAX_MEM_PSI    Max memory PSI some avg10 percent (default: 25; 0 disables).
  CHECKS_LOCK_MAX_CPU_PSI    Max CPU PSI some avg10 percent (default: 80; 0 disables).
  CHECKS_LOCK_MAX_LOAD       Max 1m load average (default: nproc * 3; 0 disables).
  CHECKS_LOCK_MAX_WAIT       Max seconds to wait before failing with exit 124 (default: 1800; 0 waits without bound).
  CHECKS_LOCK_POLL_INTERVAL  Seconds between admission checks while waiting (default: 1).
  CHECKS_LOCK_LOG_INTERVAL   Seconds between repeated wait log lines for the same reason (default: 30).
  CHECKS_LOCK_DIR            Slot lock directory (default: \${XDG_CACHE_HOME:-\$HOME/.cache}/checks-lock).
  CHECKS_LOCK_HELD           Non-empty passes through without taking another slot.
  CHECKS_LOCK_NPROC          Override detected CPU count (for testing).
  CHECKS_LOCK_PROC_DIR       Override /proc root for meminfo, loadavg, pressure/* and uptime (default: /proc)."

if [ $# -eq 0 ]; then
  echo "$usage" >&2
  exit 1
fi
if [ -n "${CHECKS_LOCK_HELD:-}" ]; then
  exec "$@"
fi
# WARNING: macOS has no flock and no ionice, so a host with no flock has no check slots and runs the command at once.
if ! command -v flock >/dev/null; then
  CHECKS_LOCK_HELD=1 exec nice -n 10 "$@"
fi

fail_var() {
  echo "checks-lock: invalid $1='$2' ($3)." >&2
  exit 1
}

# WARNING: bash arithmetic reads a leading 0 as octal (08 is an error, 010 is 8), so 10# reads the value as decimal.
set_int() {
  local digits=${3#"${3%%[!0]*}"}
  [[ $3 =~ ^[0-9]+$ ]] || fail_var "$2" "$3" "expected integer >= $4"
  digits=${digits:-0}
  ((${#digits} < 19)) || [[ ${#digits} -eq 19 && ! $digits > 9223372036854775807 ]] ||
    fail_var "$2" "$3" "expected integer <= 9223372036854775807"
  ((10#$digits >= $4)) || fail_var "$2" "$3" "expected integer >= $4"
  printf -v "$1" '%d' "$((10#$digits))"
}

require_nonneg_num() {
  [[ $2 =~ ^[0-9]+([.][0-9]+)?$ ]] || fail_var "$1" "$2" "expected number >= 0"
}

require_pos_num() {
  [[ $2 =~ ^[0-9]+([.][0-9]+)?$ ]] && awk -v v="$2" 'BEGIN { exit !((v + 0) > 0) }' ||
    fail_var "$1" "$2" "expected number > 0"
}

detect_nproc() {
  if [ -n "${CHECKS_LOCK_NPROC:-}" ]; then
    printf '%s\n' "$CHECKS_LOCK_NPROC"
  elif command -v nproc >/dev/null 2>&1; then
    nproc
  elif command -v getconf >/dev/null 2>&1; then
    getconf _NPROCESSORS_ONLN
  elif command -v sysctl >/dev/null 2>&1; then
    sysctl -n hw.ncpu
  else
    printf '1\n'
  fi
}

set_int nproc_val CHECKS_LOCK_NPROC "$(detect_nproc)" 1

default_slots=$((nproc_val / 2))
if [ "$default_slots" -lt 1 ]; then
  default_slots=1
fi
set_int slots CHECKS_LOCK_SLOTS "${CHECKS_LOCK_SLOTS:-$default_slots}" 1

set_int min_mem_mb CHECKS_LOCK_MIN_MEM_MB "${CHECKS_LOCK_MIN_MEM_MB:-2048}" 0

max_mem_psi=${CHECKS_LOCK_MAX_MEM_PSI:-25}
require_nonneg_num CHECKS_LOCK_MAX_MEM_PSI "$max_mem_psi"

max_cpu_psi=${CHECKS_LOCK_MAX_CPU_PSI:-80}
require_nonneg_num CHECKS_LOCK_MAX_CPU_PSI "$max_cpu_psi"

max_load=${CHECKS_LOCK_MAX_LOAD:-$((nproc_val * 3))}
require_nonneg_num CHECKS_LOCK_MAX_LOAD "$max_load"

set_int max_wait CHECKS_LOCK_MAX_WAIT "${CHECKS_LOCK_MAX_WAIT:-1800}" 0

poll_interval=${CHECKS_LOCK_POLL_INTERVAL:-1}
require_pos_num CHECKS_LOCK_POLL_INTERVAL "$poll_interval"

set_int log_interval CHECKS_LOCK_LOG_INTERVAL "${CHECKS_LOCK_LOG_INTERVAL:-30}" 0

proc_dir=${CHECKS_LOCK_PROC_DIR:-/proc}
dir=${CHECKS_LOCK_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/checks-lock}
mkdir -p "$dir"

ge_positive() {
  awk -v val="$1" -v limit="$2" 'BEGIN { exit !((limit + 0) > 0 && (val + 0) >= (limit + 0)) }'
}

read_psi_avg10() {
  [ -r "$1" ] || return 0
  awk '$1 == "some" { for (i = 2; i <= NF; i++) if ($i ~ /^avg10=/) { sub(/^avg10=/, "", $i); print $i; exit } }' "$1" 2>/dev/null || true
}

check_resources() {
  local mem_avail_mb mem_psi cpu_psi load1
  wait_reason=
  wait_detail=
  if [ "$min_mem_mb" -gt 0 ] && [ -r "$proc_dir/meminfo" ]; then
    mem_avail_mb=$(awk '$1 == "MemAvailable:" { print int($2 / 1024); exit }' "$proc_dir/meminfo" 2>/dev/null || true)
    if [ -n "$mem_avail_mb" ] && [ "$mem_avail_mb" -lt "$min_mem_mb" ]; then
      wait_reason=memory
      wait_detail="MemAvailable ${mem_avail_mb} MB is below ${min_mem_mb} MB reserve"
      return 1
    fi
  fi
  if [ -r "$proc_dir/pressure/memory" ]; then
    mem_psi=$(read_psi_avg10 "$proc_dir/pressure/memory")
    if [ -n "$mem_psi" ] && ge_positive "$mem_psi" "$max_mem_psi"; then
      wait_reason=memory
      wait_detail="memory PSI some avg10=${mem_psi} >= ${max_mem_psi}"
      return 1
    fi
  fi
  if [ -r "$proc_dir/pressure/cpu" ]; then
    cpu_psi=$(read_psi_avg10 "$proc_dir/pressure/cpu")
    if [ -n "$cpu_psi" ] && ge_positive "$cpu_psi" "$max_cpu_psi"; then
      wait_reason=load
      wait_detail="cpu PSI some avg10=${cpu_psi} >= ${max_cpu_psi}"
      return 1
    fi
  fi
  if [ -r "$proc_dir/loadavg" ]; then
    load1=$(awk '{ print $1; exit }' "$proc_dir/loadavg" 2>/dev/null || true)
    if [ -n "$load1" ] && ge_positive "$load1" "$max_load"; then
      wait_reason=load
      wait_detail="1m loadavg ${load1} >= ${max_load}"
      return 1
    fi
  fi
  return 0
}

# WARNING: SECONDS counts whole seconds from a point inside the first one, so it can reach 1 after 0.3 s, and EPOCHREALTIME follows each step of the wall clock. Thus the wait reads uptime, which only goes forward, and EPOCHREALTIME only when uptime cannot be read at the start.
# WARNING: uptime has steps of 10 ms, so a reading can be up to 10 ms behind, and the deadline adds one step (clock_step_us) so that the wait never ends early.
clock_sample() {
  local t=$1 whole frac
  [[ $t =~ ^[0-9]+([.,][0-9]+)?$ ]] || return 1
  whole=${t%%[.,]*}
  frac=${t#"$whole"}
  frac=${frac#[.,]}000000
  now_us=$((10#$whole * 1000000 + 10#${frac:0:6}))
}
read_uptime() {
  local t=
  read -r t _ 2>/dev/null <"$proc_dir/uptime" && clock_sample "$t"
}
# WARNING: the clock is picked once, so a read that fails during the wait stops the script and cannot move the start of the wait to another clock.
if read_uptime; then
  clock=uptime
  clock_step_us=10000
elif [ -n "${EPOCHREALTIME:-}" ]; then
  clock=EPOCHREALTIME
  clock_step_us=1
  clock_sample "$EPOCHREALTIME"
else
  clock=SECONDS
  clock_step_us=1000000
  now_us=$((SECONDS * 1000000))
fi
started_us=$now_us
read_clock() {
  case $clock in
    uptime) read_uptime || {
      echo "checks-lock: cannot read the clock from $proc_dir/uptime." >&2
      exit 1
    } ;;
    EPOCHREALTIME) clock_sample "$EPOCHREALTIME" ;;
    SECONDS) now_us=$((SECONDS * 1000000)) ;;
  esac
}
waited_now() {
  read_clock
  waited_us=$((now_us - started_us))
  waited=$((waited_us / 1000000))
}
# WARNING: max_wait can be as large as the integer limit, so the compare divides the wait and never multiplies max_wait.
deadline_passed() {
  local sure_us=$((waited_us - clock_step_us))
  [ "$max_wait" -gt 0 ] && [ "$sure_us" -ge 0 ] && [ $((sure_us / 1000000)) -ge "$max_wait" ]
}

waited_any=
last_reason=
last_log=-1
while :; do
  # WARNING: the clock is read before the admission check, and only a failed check that started at or after the deadline ends the wait, so the last check always runs at the deadline or later.
  waited_now
  checked_at_deadline=
  if deadline_passed; then
    checked_at_deadline=1
  fi
  if check_resources; then
    for ((slot = 0; slot < slots; slot++)); do
      exec {fd}>"$dir/slot-$slot"
      if flock -n -E 75 "$fd"; then
        break 2
      else
        code=$?
      fi
      exec {fd}>&-
      if [ "$code" -ne 75 ]; then
        echo "checks-lock: flock failed with exit code $code on $dir/slot-$slot." >&2
        exit "$code"
      fi
    done
    wait_reason=slots
    wait_detail="all $slots check slots are busy"
  fi

  if [ -n "$checked_at_deadline" ]; then
    echo "checks-lock: timed out after ${waited}s waiting ($wait_reason): $wait_detail." >&2
    exit 124
  fi
  # WARNING: a check can be slow, so the clock is read again after it, and the sleep and the log use that reading.
  waited_now
  if [ -z "$waited_any" ] || [ "$wait_reason" != "$last_reason" ] || { [ "$log_interval" -gt 0 ] && [ $((waited - last_log)) -ge "$log_interval" ]; }; then
    if [ "$max_wait" -gt 0 ]; then
      echo "checks-lock: waiting ($wait_reason): $wait_detail (waited ${waited}s/${max_wait}s)." >&2
    else
      echo "checks-lock: waiting ($wait_reason): $wait_detail (waited ${waited}s)." >&2
    fi
    waited_any=1
    last_reason=$wait_reason
    last_log=$waited
  fi
  if deadline_passed; then
    continue
  fi
  sleep_for=$poll_interval
  if [ "$max_wait" -gt 0 ]; then
    # WARNING: printf rounds a poll interval under 1 us to 0, so only the time to the deadline goes through printf, and the poll interval goes to sleep as it is.
    remaining=$(awk -v m="$max_wait" -v s="$clock_step_us" -v w="$waited_us" 'BEGIN { printf "%.6f\n", m + (s - w) / 1000000 }')
    if awk -v p="$poll_interval" -v r="$remaining" 'BEGIN { exit !(r < p) }'; then
      sleep_for=$remaining
    fi
  fi
  sleep "$sleep_for"
done

if [ -n "$waited_any" ]; then
  waited_now
  echo "checks-lock: admitted after ${waited}s (slot $((slot + 1))/$slots)." >&2
fi

prio=(nice -n 10)
# WARNING: a host can have flock but no ionice, so the command then runs with nice only.
if command -v ionice >/dev/null; then
  prio+=(ionice -c 2 -n 7)
fi
# WARNING: the command and every process that it starts keep the lock file open, so the slot stays taken until the last of them exits.
CHECKS_LOCK_HELD=1 CHECKS_LOCK_SLOT=$((slot + 1)) CHECKS_LOCK_SLOTS_TOTAL=$slots exec "${prio[@]}" "$@"
