#!/usr/bin/env bash
set -euo pipefail

if [ $# -eq 0 ]; then
  echo "usage: scripts/checks-lock.sh <command> [args...]
Runs the command at low priority in a check slot of this host. All the repos and worktrees of the host share the slots: 2 on mirage, 1 on other hosts." >&2
  exit 1
fi
if [ -n "${CHECKS_LOCK_HELD:-}" ]; then
  exec "$@"
fi
# WARNING: macOS has no flock and no ionice, and a push from a Mac runs this script too, so a host with no flock has no check slots and runs the command at once.
if ! command -v flock >/dev/null; then
  CHECKS_LOCK_HELD=1 exec nice -n 10 "$@"
fi

case "${CHECKS_LOCK_HOST:-$(hostname -s)}" in
  mirage) slots=2 ;;
  *) slots=1 ;;
esac
dir=${CHECKS_LOCK_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/checks-lock}
mkdir -p "$dir"

waiting=
while :; do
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
  if [ -z "$waiting" ]; then
    echo "checks-lock: all $slots check slots of this host are busy, so this waits for the first one that frees up." >&2
    waiting=1
  fi
  sleep 1
done

prio=(nice -n 10)
# WARNING: a host can have flock but no ionice, so the command then runs with nice only.
if command -v ionice >/dev/null; then
  prio+=(ionice -c 2 -n 7)
fi
# WARNING: the command and every process that it starts keep the lock file open, so the slot stays taken until the last of them exits.
CHECKS_LOCK_HELD=1 exec "${prio[@]}" "$@"
