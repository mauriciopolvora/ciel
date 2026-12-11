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
  CHECKS_LOCK_PROC_DIR       Override /proc root for meminfo, loadavg and pressure/* (default: /proc)."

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

require_pos_int() {
  [[ $2 =~ ^[1-9][0-9]*$ ]] || fail_var "$1" "$2" "expected integer >= 1"
}

# WARNING: bash arithmetic reads a number with a leading 0 as octal, and 08 or 09 then stops the wait loop and runs the command with no slot, so each caller stores the value in base 10.
require_nonneg_int() {
  [[ $2 =~ ^[0-9]+$ ]] || fail_var "$1" "$2" "expected integer >= 0"
  printf -v "$3" '%d' "$((10#$2))"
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

nproc_val=$(detect_nproc)
require_pos_int CHECKS_LOCK_NPROC "$nproc_val"

default_slots=$((nproc_val / 2))
if [ "$default_slots" -lt 1 ]; then
  default_slots=1
fi
slots=${CHECKS_LOCK_SLOTS:-$default_slots}
require_pos_int CHECKS_LOCK_SLOTS "$slots"

min_mem_mb=${CHECKS_LOCK_MIN_MEM_MB:-2048}
require_nonneg_int CHECKS_LOCK_MIN_MEM_MB "$min_mem_mb" min_mem_mb

max_mem_psi=${CHECKS_LOCK_MAX_MEM_PSI:-25}
require_nonneg_num CHECKS_LOCK_MAX_MEM_PSI "$max_mem_psi"

max_cpu_psi=${CHECKS_LOCK_MAX_CPU_PSI:-80}
require_nonneg_num CHECKS_LOCK_MAX_CPU_PSI "$max_cpu_psi"

max_load=${CHECKS_LOCK_MAX_LOAD:-$((nproc_val * 3))}
require_nonneg_num CHECKS_LOCK_MAX_LOAD "$max_load"

max_wait=${CHECKS_LOCK_MAX_WAIT:-1800}
require_nonneg_int CHECKS_LOCK_MAX_WAIT "$max_wait" max_wait

poll_interval=${CHECKS_LOCK_POLL_INTERVAL:-1}
require_pos_num CHECKS_LOCK_POLL_INTERVAL "$poll_interval"

log_interval=${CHECKS_LOCK_LOG_INTERVAL:-30}
require_nonneg_int CHECKS_LOCK_LOG_INTERVAL "$log_interval" log_interval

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

# WARNING: SECONDS counts whole seconds of the wall clock, so a wait read with it can end almost a second early. bash 5 has EPOCHREALTIME in microseconds, and an older bash falls back to whole seconds of date.
now_us() {
  if [ -n "${EPOCHREALTIME:-}" ]; then
    now=${EPOCHREALTIME//[.,]/}
  else
    now=$(date +%s)000000
  fi
}
now_us
started=$now
waited_any=
last_reason=
last_log=-1
while :; do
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

  # WARNING: the timeout comes only after a failed admission check, so the last poll sleep ends at the deadline and one more check runs there.
  now_us
  waited_us=$((now - started))
  waited=$((waited_us / 1000000))
  if [ "$max_wait" -gt 0 ] && [ "$waited_us" -ge $((max_wait * 1000000)) ]; then
    echo "checks-lock: timed out after ${waited}s waiting ($wait_reason): $wait_detail." >&2
    exit 124
  fi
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
  sleep_for=$poll_interval
  if [ "$max_wait" -gt 0 ]; then
    sleep_for=$(awk -v p="$poll_interval" -v r="$((max_wait * 1000000 - waited_us))" 'BEGIN { r /= 1000000; printf "%.6f\n", (p < r ? p : r) }')
  fi
  sleep "$sleep_for"
done

if [ -n "$waited_any" ]; then
  now_us
  echo "checks-lock: admitted after $(((now - started) / 1000000))s (slot $((slot + 1))/$slots)." >&2
fi

prio=(nice -n 10)
# WARNING: a host can have flock but no ionice, so the command then runs with nice only.
if command -v ionice >/dev/null; then
  prio+=(ionice -c 2 -n 7)
fi
# WARNING: the command and every process that it starts keep the lock file open, so the slot stays taken until the last of them exits.
CHECKS_LOCK_HELD=1 CHECKS_LOCK_SLOT=$((slot + 1)) CHECKS_LOCK_SLOTS_TOTAL=$slots exec "${prio[@]}" "$@"
