#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."

script=.agents/skills/verify-ciel/scripts/ciel-verify.sh
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-verify-helpers.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
eval "$(awk '/^(launcher_rows_in|launcher_rows_now|snapshot|first_app_row_font|log_line|wait_front)\(\) \{/,/^\}/' "$script")"
evidence_dir() { printf '%s\n' "$scratch"; }

expect() {
    local want="$1" name="$2" got="$3"
    if [[ "$got" != "$want" ]]; then
        printf 'FAIL %s: got "%s", expected "%s"\n' "$name" "$got" "$want"
        failures=$((failures + 1))
    fi
}

rows_of() {
    printf '%s\n' "$1" >"$scratch/tree.ax.txt"
    launcher_rows_in "$scratch/tree.ax.txt" || printf 'exit %s\n' "$?"
}

window='AXWindow title="Ciel" description="system dialog"'
field='  AXTextField description="Search apps and commands"'
empty="$window
$field"
two_rows='  AXScrollArea description="scroll area"
    AXTable description="Search results"
      AXRow description="table row"
        AXCell description="Automator, Application"
      AXRow description="table row"
        AXCell description="Calculator, Application"'
expect 0 "an empty launcher with no scroll area" "$(rows_of "$empty")"
expect 2 "a launcher with 2 rows" "$(rows_of "$empty
$two_rows")"
expect "exit 1" "a tree with a read error" "$(rows_of "$empty
  AXReadError")"
expect "exit 1" "a tree with no search field" "$(rows_of "$window")"
expect "exit 1" "a tree with no launcher window" "$(rows_of 'AXWindow title="Ciel Settings" description="dialog"')"
expect 0 "rows of another window do not count" "$(rows_of "$empty
AXWindow title=\"Ciel Settings\" description=\"dialog\"
$two_rows")"
expect 1 "a row with no title or description" "$(rows_of "$empty
  AXScrollArea description=\"scroll area\"
    AXTable description=\"Search results\"
      AXRow
        AXCell description=\"Calculator, Application\"")"

# WARNING: bash runs each read in a subshell, so the stub counts its reads in a file.
ax_tree() {
    local n
    n=$(($(wc -l <"$scratch/reads") + 1))
    printf 'read\n' >>"$scratch/reads"
    ((n > failed_reads)) || return 3
    printf '%s\n' "$empty"
}
sleep() { :; }
rows_now() {
    : >"$scratch/reads"
    failed_reads="$1"
    launcher_rows_now gone || printf 'exit %s' "$?"
    printf ' after %s reads' "$(wc -l <"$scratch/reads" | tr -d ' ')"
}
expect "exit 3" "snapshot returns the failure of the AX read" "$(
    : >"$scratch/reads"
    failed_reads=1
    if snapshot gone >/dev/null; then printf 'exit 0'; else printf 'exit %s' "$?"; fi
)"
expect "0
 after 2 reads" "a failed AX read is read again" "$(rows_now 1)"
expect "exit 1 after 5 reads" "5 failed AX reads fail" "$(rows_now 5)"

row_one="Automator, Application"
launcher_rows() { printf '%s\n' "$row_one"; }
font_of() {
    printf '%s\n' "${@:2}" >"$scratch/ciel.log"
    first_app_row_font "$1" 0 || printf 'exit %s\n' "$?"
}
good="Ciel: type drawn: first app row Automator, Application: Mona Sans VF 16 pt opsz 16"
expect "Mona Sans VF 16 pt opsz 16" "a new line for the first row" "$(font_of 0 "$good")"
expect "Mona Sans VF 16 pt opsz 16" "the last new line wins" \
    "$(font_of 0 "Ciel: type drawn: first app row Calculator, Application: Helvetica 16 pt" "$good")"
expect "the first app row is \"Automator, Application\", and the last line is: Automator, Application: Helvetica 16 pt
exit 1" "the first row draws in another face" \
    "$(font_of 0 "Ciel: type drawn: first app row Automator, Application: Helvetica 16 pt")"
expect "the first app row is \"Automator, Application\", and the last line is: Calculator, Application: Mona Sans VF 16 pt
exit 1" "a line for another row" "$(font_of 0 "Ciel: type drawn: first app row Calculator, Application: Mona Sans VF 16 pt")"
expect "Ciel wrote no type drawn line for the first app row after the query
exit 1" "a line from before the query" "$(font_of 1 "$good")"
row_one="Almost Maximize, Window Management"
expect "the first row is \"Almost Maximize, Window Management\", not an app
exit 1" "a first row that is not an app" "$(font_of 0 "$good")"

# WARNING: SECONDS also counts real time, and a busy host can add a second between two reads. After unset, it is a plain variable that only the stub of sleep changes.
unset SECONDS
SECONDS=0
sleep() { SECONDS=$((SECONDS + 3)); }
frontmost_app() {
    printf '%s\n' "$osa_limit" >>"$scratch/limits"
    printf '%s\n' "$front_app"
}
front_with() {
    local out status=0
    : >"$scratch/limits"
    front_app="$1"
    out="$(wait_front 42)" || status=$?
    printf '%s|%s|%s' "$status" "$out" "$(paste -sd ' ' "$scratch/limits")"
}
expect "0||10" "wait_front finds the pid at once" "$(front_with "42, TextEdit")"
expect "1|7, Finder|10 7 4 1" "wait_front stops after 10 s, and each read stops within the time left" "$(front_with "7, Finder")"

# WARNING: exit and the EXIT trap act only on the main shell, so each case runs in its own bash, on all of the script above its commands.
{
    sed -e '/^\[\[ \$# -ge 1 \]\] || usage$/,$d' -e 's|^bundle_id=.*|bundle_id=verify|' "$script"
    cat <<'STUBS'
evidence_dir() { printf '%s\n' "$scratch"; }
ciel_pid() { [[ "$ciel" == runs ]] && printf '42\n'; }
osa() { if [[ "$*" == *close-alerts.js* ]]; then printf '%s\n' "$alert"; fi; }
screencapture() { :; }
sleep() { :; }
doctor() { printf 'doctor ran\n'; }
cleanup() { printf 'cleanup ran\n'; }
owned=1
eval "$drive"
STUBS
} >"$scratch/journey.sh"
journey_with() {
    local out status=0
    out="$(scratch="$scratch" CI=true ciel="$1" alert="$2" drive="$3" bash "$scratch/journey.sh" 2>&1)" || status=$?
    printf '%s\nexit %s\n' "$out" "$status"
}
ends_with() {
    printf 'FAIL %s\nDoctor after the failure:\ndoctor ran\ncleanup ran\nexit 1' "$1"
}
expect "$(ends_with "step: no row. See gone.ax.txt and gone.png.")" "a crash of Ciel keeps the message of the step" \
    "$(journey_with crashed "" 'wait_for row 1 || fail_with_evidence gone "step: no row."')"
expect "$(ends_with "no Ciel instance from this script is running. Run launch first.")" "a snapshot of a crashed Ciel says why the journey ends" \
    "$(journey_with crashed "" 'snapshot gone >/dev/null')"
covered="close-alerts: the \"The file can't be found.\" alert covers the capture: CoreServicesUIAgent"
expect "$(ends_with "$covered")" "an open alert in shot says why the journey ends" \
    "$(journey_with runs "open CoreServicesUIAgent" 'shot gone >/dev/null')"
expect "$(ends_with "$covered")" "an open alert in shot_window says why the journey ends" \
    "$(journey_with runs "open CoreServicesUIAgent" 'shot_window gone Ciel >/dev/null')"
expect "$(ends_with "step: no row. See gone.ax.txt. No screenshot: $covered")" "an open alert joins the message of a failed step" \
    "$(journey_with runs "open CoreServicesUIAgent" 'fail_with_evidence gone "step: no row."')"

# close-alerts.js runs in osascript on macOS. Here node runs it on a System Events that the case makes.
alerts_with() {
    local out status=0
    out="$(
        node - "$PWD/.agents/skills/verify-ciel/scripts/close-alerts.js" "$1" 2>&1 <<'JS'
const [file, first] = process.argv.slice(2);
let open = true;
const alert = {
  staticTexts: { value: () => ["The file can\u2019t be found."] },
  buttons: { byName: () => ({ click: () => (open = false) }) },
};
const kinds = {
  quit: {
    name: () => {
      throw new Error("Error: Can't get object. (-1728)");
    },
  },
  finder: { name: () => "Finder", windows: () => [] },
};
const agent = { name: () => "CoreServicesUIAgent", windows: () => (open ? [alert] : []) };
const events = { processes: () => [kinds[first], agent] };
const source = require("node:fs").readFileSync(file, "utf8");
const run = new Function("Application", "delay", source + "\nreturn run();");
try {
  console.log(run(() => events, () => {}));
} catch (error) {
  console.log(String(error));
  process.exit(1);
}
JS
    )" || status=$?
    printf '%s|%s' "$status" "$(head -n 1 <<<"$out")"
}
expect "0|closed CoreServicesUIAgent" "close-alerts closes the alert next to another process" "$(alerts_with finder)"
expect "0|closed CoreServicesUIAgent" "close-alerts passes over a process that quit before the read of its name" "$(alerts_with quit)"

if ((failures > 0)); then
    printf 'check-verify-helpers: %s cases failed\n' "$failures"
    exit 1
fi
printf 'check-verify-helpers: every case gave the expected result.\n'
