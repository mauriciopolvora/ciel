#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../../.." && pwd)"
run_dir="$repo/.build/verify"
evidence_root="$run_dir/evidence"
readme_decoys=1500
readme_root=""
type_dir=""
type_root=""
matched_tree=""
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$repo/Resources/Info.plist").verify"
app="$run_dir/CielVerify.app"
binary="$app/Contents/MacOS/Ciel"
pid_file="$run_dir/ciel.pid"
started_file="$run_dir/started-apps"
finder_file="$run_dir/finder-window"
lock="$run_dir/run.lock"
owned=0

usage() {
    cat >&2 <<USAGE
Usage: ciel-verify.sh <command>
  launch [--fresh]        copy dist/Ciel.app as $bundle_id and start it.
                          --fresh keeps onboarding; without it the launcher opens at launch.
  doctor                  check that the instance is ours, runs the HEAD commit, and is driveable.
  press <key>             press a key: ctrl+opt+space, escape, return, tab, down, up, cmd+comma,
                          ctrl+opt+cmd+j.
  menu <item>             click the item with that title in the menu of Ciel's menu bar icon.
  open-again              open the running copy again from its app bundle, as a double-click in Applications does.
  click-row <text>        click the launcher row whose accessibility description starts with that text.
  click-labeled <title> <label>
                          click the button with that accessibility description in Ciel's window with that title.
  close <title>           click the close button of Ciel's window with that title.
  click <title> <button>  click the button with that title in Ciel's window with that title.
  tab <title> <section>   click the Settings section with that title in Ciel's window with that title.
  type <text>             type text into the focused field.
  snapshot <name>         write the accessibility tree of Ciel's windows to <name>.ax.txt and print it.
  shot <name>             write a screenshot to <name>.png.
  fixture file-search     write a file and a decoy with a unique word in ~/Ciel Verify <run id>/. Ciel's own
                          index finds them through file events. The folder stays after the run.
  wait-for <regex> [s]    wait until a read of the accessibility tree matches the extended regex (default 10 s).
  wait-gone <regex> [s]   wait until a read of the tree succeeds and no longer matches.
  journey <feature>       launch, doctor, drive one feature, clean up: launcher-search, open-app,
                          file-search, window-commands, settings, onboarding, typography, whats-new,
                          or all.
  cleanup                 stop what this script started. Keeps the evidence.
Evidence goes to .build/verify/evidence/<run id>/, and .build/verify/evidence/latest points at the newest run.
USAGE
    exit 64
}

# WARNING: many callers send the stdout of a helper to /dev/null. A fail in the main shell ends the script, so it writes to the stdout that the script started with. A fail in a subshell ends only the subshell, so its caller gets the text.
exec 3>&1
fail() {
    if ((BASH_SUBSHELL == 0)); then exec >&3; fi
    printf 'FAIL %s\n' "$*"
    exit 1
}

on_exit() {
    local status=$?
    exec >&3
    if [[ $owned -eq 1 && $status -ne 0 ]]; then
        printf 'Doctor after the failure:\n'
        (doctor) || true
    fi
    if [[ $owned -eq 1 ]]; then cleanup; fi
    if [[ -n "$type_root" ]]; then rm -rf "$type_root" && printf 'removed %s\n' "$type_root"; fi
}
trap on_exit EXIT

osa() {
    perl -e 'alarm shift; exec @ARGV' "${osa_limit:-20}" osascript "$@"
}

evidence_dir() {
    if [[ ! -L "$evidence_root/latest" ]]; then new_evidence_dir; fi
    printf '%s\n' "$evidence_root/$(readlink "$evidence_root/latest")"
}

new_evidence_dir() {
    local id
    id="$(date -u +%Y%m%dT%H%M%SZ)-$$"
    mkdir -p "$evidence_root/$id"
    ln -sfn "$id" "$evidence_root/latest"
}

pid_runs() {
    [[ "$(ps -p "$1" -o comm= 2>/dev/null)" == "$2" ]]
}

ciel_pid() {
    [[ -f "$pid_file" ]] || return 1
    local pid
    pid="$(cat "$pid_file")"
    pid_runs "$pid" "$binary" || return 1
    printf '%s\n' "$pid"
}

other_ciel() {
    local pid comm
    ps -axo pid=,comm= | while read -r pid comm; do
        if [[ "$comm" == */Contents/MacOS/Ciel && "$comm" != "$binary" ]]; then printf '%s %s\n' "$pid" "$comm"; fi
    done
}

take_lock() {
    mkdir -p "$run_dir"
    perl -e 'open(my $fh, ">&=", 9) or exit 1; my @a = stat($fh); my @b = stat($ARGV[0]); exit !(@b && "@a[0,1]" eq "@b[0,1]")' \
        "$lock" 2>/dev/null || exec 9>>"$lock"
    perl -e 'use Fcntl ":flock"; open(my $fh, ">&=", 9) or exit 2; flock($fh, LOCK_EX | LOCK_NB) or exit 1' ||
        fail "$1: another run of this script is driving Ciel. Wait for it to end."
}

launch() {
    local fresh=0 fixture=0 updated=0 others seen
    case "${1:-}" in
    --fresh) fresh=1 ;;
    typography) fixture=1 ;;
    whats-new) updated=1 ;;
    esac
    take_lock launch
    if ciel_pid >/dev/null; then fail "launch: an instance from this script is still running. Run cleanup first."; fi
    others="$(other_ciel)"
    if [[ -n "$others" ]]; then
        fail "launch: another Ciel is running and holds the launcher shortcut. Quit it first: $others"
    fi
    [[ -d "$repo/dist/Ciel.app" ]] || fail "launch: dist/Ciel.app is missing. Run bash scripts/build.sh first."
    owned=1
    if [[ $fixture -eq 1 ]]; then type_fixture "$(date -u +%Y%m%dT%H%M%SZ)-$$"; fi
    mkdir -p "$run_dir"
    rm -rf "$app"
    ditto "$repo/dist/Ciel.app" "$app"
    /usr/libexec/PlistBuddy -c "Set CFBundleIdentifier $bundle_id" "$app/Contents/Info.plist"
    seen="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
    if [[ $updated -eq 1 ]]; then
        seen=0.0.0
        /usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $(newest_whats_new)" "$app/Contents/Info.plist"
    fi
    codesign --force --sign - --preserve-metadata=entitlements,flags "$app" 2>/dev/null
    defaults delete "$bundle_id" >/dev/null 2>&1 || true
    defaults write "$bundle_id" SUEnableAutomaticChecks -bool false
    if [[ $fresh -eq 0 ]]; then
        defaults write "$bundle_id" onboarded -bool true
        defaults write "$bundle_id" fileSearchEnabled -bool true
        if [[ -n "$type_dir" ]]; then defaults write "$bundle_id" fileFolders -array "$type_dir"; fi
        defaults write "$bundle_id" lastSeenVersion -string "$seen"
    fi
    new_evidence_dir
    nohup "$binary" >"$(evidence_dir)/ciel.log" 2>&1 3>&- 9>&- &
    printf '%s\n' "$!" >"$pid_file"
    disown
    local ready="Search apps and commands"
    [[ $fresh -eq 1 ]] && ready="Set Up Ciel"
    [[ $updated -eq 1 ]] && ready="AXWindow title=\"What's New in Ciel\""
    wait_for "$ready" 15 || fail "launch: Ciel did not show \"$ready\" within 15 s. See $(evidence_dir)/ciel.log."
    printf 'PASS launch pid %s, evidence in %s\n' "$(ciel_pid)" "$(evidence_dir)"
}

newest_whats_new() {
    plutil -extract 0.version raw -o - "$repo/Resources/WhatsNew/whats-new.json" ||
        fail "launch: Resources/WhatsNew/whats-new.json has no first entry with a version."
}

ax_tree() {
    local pid
    pid="$(ciel_pid)" || fail "no Ciel instance from this script is running. Run launch first."
    osa -l JavaScript "$here/ax-tree.js" "$pid"
}

ax_match() {
    local tree status=0
    tree="$(ax_tree 2>/dev/null)" || return 3
    if [[ "${2:-}" == complete ]] && grep -q 'AXReadError' <<<"$tree"; then return 3; fi
    grep -Eq -- "$1" <<<"$tree" || status=$?
    matched_tree="$tree"
    return "$status"
}

check_regex() {
    local status=0
    grep -Eq -- "$2" </dev/null || status=$?
    [[ $status -ne 2 ]] || fail "$1: grep cannot read the regex $2"
}

wait_for() {
    local deadline=$((SECONDS + ${2:-10})) status
    check_regex wait-for "$1"
    while :; do
        ((deadline > SECONDS)) || return 1
        status=0
        ax_match "$1" || status=$?
        [[ $status -eq 0 ]] && return 0
        sleep 0.3
    done
    return 1
}

wait_gone() {
    local deadline=$((SECONDS + ${2:-10})) status gone=0
    check_regex wait-gone "$1"
    while :; do
        ((deadline > SECONDS)) || return 1
        status=0
        ax_match "$1" complete || status=$?
        # WARNING: a read that drops one label looks like a pass. Two reads in a row without the match make it gone.
        if [[ $status -eq 1 ]]; then gone=$((gone + 1)); else gone=0; fi
        ((gone < 2)) || return 0
        sleep 0.3
    done
    return 1
}

doctor() {
    local pid trusted tree built head changed
    pid="$(ciel_pid)" || fail "doctor: no Ciel instance from this script is running."
    printf 'ok   process %s runs %s\n' "$pid" "$binary"
    [[ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" == "$bundle_id" ]] ||
        fail "doctor: the copy does not run as $bundle_id."
    printf 'ok   bundle id %s, so the installed Ciel keeps its settings\n' "$bundle_id"
    printf 'ok   build %s\n' "$(defaults read "$app/Contents/Info" CFBundleShortVersionString)"
    built="$(/usr/libexec/PlistBuddy -c 'Print CielGitCommit' "$app/Contents/Info.plist" 2>/dev/null)" ||
        fail "doctor: dist/Ciel.app has no CielGitCommit, so no one can tell which commit it runs. Build it with bash scripts/build.sh from the git checkout."
    head="$(git -C "$repo" rev-parse -q --verify --short=7 'HEAD^{commit}')" || fail "doctor: cannot read the HEAD commit of $repo."
    [[ "$built" == "$head" ]] ||
        fail "doctor: dist/Ciel.app was built from $built, not from HEAD $head. Run bash scripts/build.sh again."
    printf 'ok   commit %s, the HEAD that you drive\n' "$head"
    changed="$(git -C "$repo" status --porcelain -- Sources Resources Package.swift Package.resolved)"
    if [[ -n "$changed" ]]; then
        printf 'note the tree has changes that are not in a commit, so this run proves no commit. A verdict needs a clean tree:\n%s\n' "$changed"
    fi
    trusted="$(osa -l JavaScript -e 'ObjC.import("ApplicationServices"); $.AXIsProcessTrusted()')"
    [[ "$trusted" == true ]] ||
        fail "doctor: this terminal has no Accessibility access. Grant it in System Settings > Privacy & Security > Accessibility."
    printf 'ok   Accessibility access for the driver and the Ciel it started\n'
    tree="$(ax_tree)" || fail "doctor: System Events cannot read Ciel's windows."
    if grep -q 'Launcher shortcut unavailable' <<<"$tree"; then
        fail "doctor: Ciel could not register the launcher shortcut. Another app holds Control-Option-Space."
    fi
    printf 'ok   Ciel answers System Events and shows no shortcut warning\n'
}

guard_input() {
    local others
    ciel_pid >/dev/null || fail "$1: no Ciel instance from this script is running, so the keys could reach another app. Run launch first."
    others="$(other_ciel)"
    [[ -z "$others" ]] || fail "$1: another Ciel is running, so the keys could drive it instead of the copy: $others"
}

press() {
    local code mods=""
    case "$1" in
    ctrl+opt+space) code=49 mods=" using {control down, option down}" ;;
    escape) code=53 ;;
    return) code=36 ;;
    tab) code=48 ;;
    down) code=125 ;;
    up) code=126 ;;
    cmd+comma) code=43 mods=" using {command down}" ;;
    ctrl+opt+cmd+j) code=38 mods=" using {control down, option down, command down}" ;;
    *) fail "press: unknown key $1" ;;
    esac
    guard_input press
    osa -e "tell application \"System Events\" to key code $code$mods"
}

close_window() {
    local pid
    guard_input close
    pid="$(ciel_pid)"
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'click (first button of window (item 2 of argv) whose subrole is "AXCloseButton")' -e 'end tell' -e 'end run' \
        "$pid" "$1" >/dev/null
}

click_button() {
    local pid
    guard_input click
    pid="$(ciel_pid)"
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'tell window (item 2 of argv)' \
        -e 'if exists (first button whose title is (item 3 of argv)) then' \
        -e 'click (first button whose title is (item 3 of argv))' \
        -e 'else' -e 'click (first button of scroll area 1 whose title is (item 3 of argv))' -e 'end if' \
        -e 'end tell' -e 'end tell' -e 'end run' \
        "$pid" "$1" "$2" >/dev/null
}

click_tab() {
    local pid
    guard_input click
    pid="$(ciel_pid)"
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'tell window (item 2 of argv)' \
        -e 'click (first radio button of tab group 1 whose title is (item 3 of argv))' \
        -e 'end tell' -e 'end tell' -e 'end run' \
        "$pid" "$1" "$2" >/dev/null
}

fail_with_evidence() {
    local shown
    # WARNING: fail exits, and || true cannot catch an exit, so each capture runs in a subshell.
    (snapshot "$1") >/dev/null 2>&1 || true
    shown="$(shot "$1" 2>&1)" || fail "$2 See $1.ax.txt. No screenshot: ${shown##*FAIL }"
    fail "$2 See $1.ax.txt and $1.png."
}

menu_item() {
    local pid state
    guard_input menu
    pid="$(ciel_pid)"
    state="$(osa -l JavaScript "$here/menu-open.js" "$pid")" || return 1
    if [[ $state != closed ]]; then
        echo "the menu of the menu bar icon is open already" >&2
        return 1
    fi
    # WARNING: a click on a menu bar icon waits until its menu closes, so the first call ignores the answer and the second one picks the item. On the macOS 15 CI runner the icon does not show and the menu window never opens, so the second call waits for the item in the tree, not for the window.
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'ignoring application responses' -e 'click menu bar item 1 of (last menu bar)' -e 'end ignoring' \
        -e 'end tell' -e 'end run' "$pid" >/dev/null || return 1
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'set extra to menu bar item 1 of (last menu bar)' \
        -e 'repeat 20 times' -e 'if exists menu item (item 2 of argv) of menu 1 of extra then exit repeat' -e 'delay 0.25' -e 'end repeat' \
        -e 'click menu item (item 2 of argv) of menu 1 of extra' -e 'end tell' -e 'end run' "$pid" "$1" >/dev/null
}

open_again() {
    local pid others other listed
    guard_input open-again
    pid="$(ciel_pid)"
    open "$app" || return 1
    sleep 1
    # WARNING: when the copy quit before open, Launch Services starts a new one that cleanup cannot see. Stop it and fail.
    listed="$(copy_pids)" || fail "open-again: cannot list the processes, so it cannot prove that open started no second copy."
    others="$(grep -vx "$pid" <<<"$listed" || true)"
    if [[ -n "$others" ]]; then
        while read -r other; do kill "$other" 2>/dev/null || true; done <<<"$others"
        fail "open-again: open started another copy next to pid $pid, so it did not open the running copy again. Stopped: $(tr '\n' ' ' <<<"$others")"
    fi
    [[ "$(ciel_pid)" == "$pid" ]] || fail "open-again: copy pid $pid stopped, so open did not open the running copy again."
}

copy_pids() {
    local pid comm list
    list="$(ps -axo pid=,comm=)" || return 1
    while read -r pid comm; do
        if [[ "$comm" == "$binary" ]]; then printf '%s\n' "$pid"; fi
    done <<<"$list"
}

click_row() {
    local pid point x y
    guard_input click-row
    pid="$(ciel_pid)"
    point="$(osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'tell table 1 of scroll area 1 of window "Ciel"' -e 'repeat with i from 1 to count of rows' \
        -e 'set target to UI element 1 of row i' \
        -e 'if description of target starts with (item 2 of argv) then' \
        -e 'set {x, y} to position of target' -e 'set {w, h} to size of target' \
        -e 'return ((x + w div 2) as text) & " " & ((y + h div 2) as text)' \
        -e 'end if' -e 'end repeat' -e 'end tell' -e 'end tell' \
        -e 'error "no launcher row starts with " & (item 2 of argv)' -e 'end run' "$pid" "$1")" || return 1
    # WARNING: click at of System Events sends no mouse event, so the table never sees a click. Post a real one.
    read -r x y <<<"$point"
    osa -l JavaScript "$here/click-at.js" "$pid" "$x" "$y" >/dev/null
}

click_labeled() {
    local pid
    guard_input click-labeled
    pid="$(ciel_pid)"
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'tell scroll area 1 of window (item 2 of argv)' -e 'repeat with i from 1 to count of buttons' \
        -e 'if description of button i is (item 3 of argv) then' -e 'click button i' -e 'return' -e 'end if' \
        -e 'end repeat' -e 'end tell' -e 'end tell' \
        -e 'error "no button is labeled " & (item 3 of argv)' -e 'end run' "$pid" "$1" "$2" >/dev/null
}

type_text() {
    guard_input type
    osa -e 'on run argv' -e 'tell application "System Events" to keystroke (item 1 of argv)' -e 'end run' "$1"
}

snapshot() {
    local file
    file="$(evidence_dir)/$1.ax.txt"
    ax_tree >"$file" || return
    cat "$file"
}

close_alerts() {
    [[ "${CI:-}" == true ]] || return 0
    local lines line
    lines="$(osa_limit=40 osa -l JavaScript "$here/close-alerts.js" 2>&1)" ||
        fail "close-alerts: the alert check did not run: $lines"
    while IFS= read -r line; do
        case "$line" in
        "") ;;
        "closed "*) step "clicked OK in the \"The file can't be found.\" alert of ${line#closed } and it closed before the capture" ;;
        *) fail "close-alerts: the \"The file can't be found.\" alert covers the capture: ${line#open }" ;;
        esac
    done <<<"$lines"
}

shot() {
    close_alerts
    screencapture -x "$(evidence_dir)/$1.png"
    printf 'wrote %s\n' "$(evidence_dir)/$1.png"
}

shot_window() {
    local pid rect
    pid="$(ciel_pid)" || fail "no Ciel instance from this script is running. Run launch first."
    close_alerts
    rect="$(osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'set {x, y} to position of window (item 2 of argv)' -e 'set {w, h} to size of window (item 2 of argv)' \
        -e 'return (x as text) & "," & (y as text) & "," & (w as text) & "," & (h as text)' -e 'end tell' -e 'end run' \
        "$pid" "$2" 2>/dev/null)" || rect=""
    if [[ "$rect" =~ ^-?[0-9]+,-?[0-9]+,[0-9]+,[0-9]+$ ]]; then
        screencapture -x -R "$rect" "$(evidence_dir)/$1.png"
        printf 'wrote %s, cropped to the %s window\n' "$(evidence_dir)/$1.png" "$2"
    else
        shot "$1"
    fi
}

app_pid() {
    pgrep -x "$1" | head -1 || true
}

stop_started_apps() {
    [[ -f "$started_file" ]] || return 0
    local pid comm
    while IFS=$'\t' read -r pid comm; do
        pid_runs "$pid" "$comm" || continue
        if [[ "${CI:-}" == true ]]; then
            kill -TERM "$pid" 2>/dev/null || true
            printf 'stopped %s %s, which this script opened\n' "$comm" "$pid"
        else
            printf 'left %s %s running: Launch Services can hand Return an instance you opened, so only CI stops it\n' "$comm" "$pid"
        fi
    done <"$started_file"
}

close_finder_window() {
    [[ -f "$finder_file" ]] || return 0
    local dir
    dir="$(cat "$finder_file")"
    [[ -n "$dir" ]] || return 0
    osa -e 'on run argv' -e 'tell application "System Events" to tell process "Finder"' -e 'repeat 20 times' \
        -e 'if not (exists window (item 1 of argv)) then exit repeat' \
        -e 'click (first button of window (item 1 of argv) whose subrole is "AXCloseButton")' -e 'delay 0.25' -e 'end repeat' \
        -e 'end tell' -e 'end run' "$(basename "$dir")" >/dev/null || true
}

cleanup() {
    local pid
    if pid="$(ciel_pid)"; then
        kill "$pid" 2>/dev/null || true
        for _ in {1..20}; do pid_runs "$pid" "$binary" || break; sleep 0.25; done
        if pid_runs "$pid" "$binary"; then kill -9 "$pid" 2>/dev/null || true; fi
        printf 'stopped Ciel %s\n' "$pid"
    fi
    stop_started_apps
    close_finder_window
    rm -rf "$app" "$pid_file" "$started_file" "$finder_file"
    if [[ -n "$readme_root" ]]; then rm -rf "$readme_root" && printf 'removed %s\n' "$readme_root"; fi
    defaults delete "$bundle_id" >/dev/null 2>&1 || true

    if [[ -L "$evidence_root/latest" ]]; then printf 'evidence kept in %s\n' "$(evidence_dir)"; fi
}

step() {
    printf 'PASS %s\n' "$*"
}

reopen_launcher() {
    press escape
    wait_gone 'Search apps and commands' 5 || fail "$1: Escape did not close the launcher."
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "$1: Control-Option-Space did not open the launcher."
}

journey_launcher_search() {
    press escape
    wait_gone 'Search apps and commands' 5 || fail "launcher-search: Escape did not close the launcher."
    step "launcher-search: Escape closes the launcher"
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "launcher-search: Control-Option-Space did not open the launcher."
    step "launcher-search: Control-Option-Space opens the launcher"
    type_text "left half"
    wait_for 'AXCell description="Left Half, ' 5 ||
        fail_with_evidence launcher-search-left-half "launcher-search: typing \"left half\" showed no Left Half row."
    snapshot launcher-search >/dev/null
    shot launcher-search >/dev/null
    step "launcher-search: \"left half\" lists the Left Half window command"
    press tab
    wait_for 'description="Search category: Apps"' 5 || fail "launcher-search: Tab did not switch the category to Apps."
    wait_gone 'AXCell description="Left Half, ' 5 || fail "launcher-search: the Apps category still lists the Left Half window command."
    step "launcher-search: Tab switches to Apps, which hides the Left Half window command"
    press tab
    wait_for 'description="Search category: Windows"' 5 || fail "launcher-search: a second Tab did not switch the category to Windows."
    wait_for 'AXCell description="Left Half, ' 5 || fail "launcher-search: the Windows category does not list Left Half."
    snapshot launcher-search-windows >/dev/null
    step "launcher-search: a second Tab switches to Windows, which lists Left Half again"
    press tab
    wait_for 'description="Search category: All"' 5 || fail "launcher-search: a third Tab did not switch the category back to All."
    wait_for 'AXCell description="Left Half, ' 5 || fail "launcher-search: the All category does not list Left Half."
    step "launcher-search: a third Tab switches back to All, which lists Left Half"
    type_text "zzqx"
    # WARNING: No matches shows only after the file and meaning searches end, and the first file index can take 10 s.
    wait_for 'value="No matches"' 15 || fail "launcher-search: a query with no match does not say No matches within 15 s."
    snapshot launcher-search-no-match >/dev/null
    if grep -qE 'AXRow|AXReadError' "$(evidence_dir)/launcher-search-no-match.ax.txt"; then
        fail "launcher-search: a query with no match still lists rows, or part of the tree could not be read."
    fi
    step "launcher-search: a query with no match lists no rows and says No matches"
    press escape
    wait_gone 'Search apps and commands' 5 || fail "launcher-search: Escape did not close the launcher."
    menu_item "Open Ciel" || fail_with_evidence launcher-search-menu "launcher-search: cannot choose Open Ciel in the menu of the menu bar icon."
    wait_for 'Search apps and commands' 5 ||
        fail_with_evidence launcher-search-menu "launcher-search: Open Ciel in the menu of the menu bar icon did not open the launcher."
    snapshot launcher-search-menu >/dev/null
    step "launcher-search: Open Ciel in the menu of the menu bar icon opens the launcher"
    press escape
    wait_gone 'Search apps and commands' 5 || fail "launcher-search: Escape did not close the launcher that the menu opened."
    open_again || fail "launcher-search: open could not open the running copy again."
    wait_for 'Search apps and commands' 5 ||
        fail_with_evidence launcher-search-open-again "launcher-search: opening the running Ciel again, as from Applications, did not open the launcher."
    snapshot launcher-search-open-again >/dev/null
    step "launcher-search: opening the running Ciel again, as from Applications, opens the launcher"
    press escape
    wait_gone 'Search apps and commands' 5 || fail "launcher-search: Escape did not close the launcher."
}

wait_front() {
    local front="" end=$((SECONDS + 10)) left
    while left=$((end - SECONDS)); ((left > 0)); do
        front="$(osa_limit="$left" frontmost_app)" || front=""
        [[ "$front" == "$1, "* ]] && return 0
        ((end > SECONDS)) || break
        sleep 0.25
    done
    printf '%s\n' "$front"
    return 1
}

journey_open_app() {
    local pid comm first selected front
    [[ -z "$(app_pid TextEdit)" ]] ||
        fail "open-app: TextEdit is already running, so the journey cannot prove that Return opens it. Quit TextEdit first."
    [[ -z "$(app_pid Calculator)" ]] ||
        fail "open-app: Calculator is already running, so the journey cannot prove that a click opens it. Quit Calculator first."
    reopen_launcher open-app
    type_text "textedit"
    wait_for 'AXCell description="TextEdit, ' 10 || fail "open-app: typing \"textedit\" showed no TextEdit row."
    snapshot open-app-results >/dev/null
    first="$(launcher_rows first)" || first=""
    selected="$(launcher_rows selected)" || selected=""
    [[ "$first" == "TextEdit, "* && "$selected" == "$first" ]] ||
        fail_with_evidence open-app-results "open-app: \"textedit\" ranks \"$first\" first and selects \"$selected\", not TextEdit."
    step "open-app: \"textedit\" lists TextEdit as the first row and selects it"
    [[ -z "$(app_pid TextEdit)" ]] || fail "open-app: TextEdit started before Return, so the journey cannot prove that Return opens it."
    press return
    for _ in {1..40}; do
        pid="$(app_pid TextEdit)"
        [[ -n "$pid" ]] && break
        sleep 0.25
    done
    [[ -n "$pid" ]] || fail "open-app: Return did not start TextEdit."
    comm="$(ps -p "$pid" -o comm=)"
    printf '%s\t%s\n' "$pid" "$comm" >>"$started_file"
    wait_gone 'Search apps and commands' 5 || fail "open-app: Return did not close the launcher."
    front="$(wait_front "$pid")" || fail_with_evidence open-app "open-app: TextEdit (pid $pid) did not come to the front. The front app is $front."
    shot open-app >/dev/null
    step "open-app: Return opens TextEdit (pid $pid), brings it to the front and closes the launcher"
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "open-app: Control-Option-Space did not open the launcher over TextEdit."
    type_text "rescan applications"
    wait_for 'AXCell description="Rescan Applications, ' 5 || fail "open-app: typing \"rescan applications\" showed no Rescan Applications row."
    press return
    wait_for 'value="Refreshing applications"' 3 || fail "open-app: Return on Rescan Applications showed no Refreshing applications message."
    wait_gone 'Search apps and commands' 5 || fail "open-app: Return on Rescan Applications did not close the launcher."
    step "open-app: Return on Rescan Applications closes the launcher and shows Refreshing applications"
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "open-app: Control-Option-Space did not open the launcher."
    type_text "calculator"
    wait_for 'AXCell description="Calculator, ' 10 || fail "open-app: typing \"calculator\" showed no Calculator row."
    [[ -z "$(app_pid Calculator)" ]] || fail "open-app: Calculator started before the click, so the journey cannot prove that the click opens it."
    click_row "Calculator, " || fail_with_evidence open-app-click "open-app: cannot click the Calculator row."
    pid=""
    for _ in {1..40}; do
        pid="$(app_pid Calculator)"
        [[ -n "$pid" ]] && break
        sleep 0.25
    done
    [[ -n "$pid" ]] || fail_with_evidence open-app-click "open-app: a click on the Calculator row did not start Calculator."
    printf '%s\t%s\n' "$pid" "$(ps -p "$pid" -o comm=)" >>"$started_file"
    wait_gone 'Search apps and commands' 5 || fail "open-app: a click on the Calculator row did not close the launcher."
    front="$(wait_front "$pid")" ||
        fail_with_evidence open-app-click "open-app: Calculator (pid $pid) did not come to the front. The front app is $front."
    shot open-app-click >/dev/null
    step "open-app: a click on the Calculator row opens Calculator (pid $pid), brings it to the front and closes the launcher"
    wait_gone 'value="Refreshing applications"' 5 || fail "open-app: the Refreshing applications message from Return did not close."
    menu_item "Rescan Applications" ||
        fail_with_evidence open-app-rescan-menu "open-app: cannot choose Rescan Applications in the menu of the menu bar icon."
    wait_for 'value="Refreshing applications"' 3 ||
        fail_with_evidence open-app-rescan-menu "open-app: Rescan Applications in the menu of the menu bar icon showed no Refreshing applications message."
    printf '%s\n' "$matched_tree" >"$(evidence_dir)/open-app-rescan-menu.ax.txt"
    step "open-app: Rescan Applications in the menu of the menu bar icon shows Refreshing applications"
}

file_fixture() {
    local id="$1"
    fixture_word="cielverify$(date +%s)$$"
    fixture_dir="$HOME/Ciel Verify $id"
    fixture_name="$fixture_word notes.txt"
    fixture_file="$fixture_dir/$fixture_name"
    decoy_file="$fixture_dir/$fixture_word draft.txt"
    mkdir -p "$fixture_dir"
    printf '%s\n' "$fixture_word" >"$fixture_file"
    printf '%s\n' "$fixture_word" >"$decoy_file"
    step "file-search: wrote $fixture_file and the decoy $decoy_file while Ciel runs"
}

readme_fixture() {
    local id="$1" package
    readme_root="$HOME/Developer/ciel-verify-$id"
    readme_dir="$readme_root/app"
    readme_file="$readme_dir/README"
    for package in $(seq 1 "$readme_decoys"); do
        mkdir -p "$readme_dir/node_modules/pkg$package"
        printf 'pkg%s\n' "$package" >"$readme_dir/node_modules/pkg$package/README"
    done
    printf '# Ciel verify %s\n' "$id" >"$readme_file"
    step "file-search: wrote $readme_file and $readme_decoys node_modules READMEs beside it while Ciel runs"
}

spotlight_state() {
    local state
    state="$(mdutil -s /System/Volumes/Data 2>&1 | tr '\n\t' '  ')" || state="unknown"
    printf '%s\n' "$state" >"$(evidence_dir)/spotlight.txt"
    if [[ "${CIEL_VERIFY_SPOTLIGHT_OFF:-}" == 1 ]] && ! grep -q 'Indexing disabled' <<<"$state"; then
        fail "file-search: CIEL_VERIFY_SPOTLIGHT_OFF is set, but mdutil says: $state"
    fi
    step "file-search: Spotlight on the data volume: $state"
}

index_line() {
    local line="" end=$((SECONDS + $3))
    while ((SECONDS <= end)); do
        line="$(grep -E "Ciel: file index ($1)" "$(evidence_dir)/$2" | tail -1)" && break
        sleep 0.25
    done
    [[ -n "$line" ]] || return 1
    printf '%s\n' "${line#*Ciel: }"
}

now_ms() {
    perl -MTime::HiRes=time -e 'printf "%.0f\n", time * 1000'
}

journey_file_search_readme() {
    local id begin found tree complete="" line
    id="$(basename "$(evidence_dir)")"
    readme_fixture "$id"
    reopen_launcher file-search
    begin="$(now_ms)"
    type_text readme
    wait_for "AXCell description=\"README, ~/Developer/ciel-verify-$id/app\"" 15 ||
        fail_with_evidence file-search-readme-missing \
            "file-search: typing \"readme\" showed no README row for ~/Developer/ciel-verify-$id/app."
    found="$(now_ms)"
    tree="$(evidence_dir)/file-search-readme.ax.txt"
    for _ in {1..10}; do
        if snapshot file-search-readme >/dev/null 2>&1 && ! grep -q 'AXReadError' "$tree" &&
            ! grep -E '^ *AXCell( |$)' "$tree" | grep -vq 'description="' &&
            grep -qF "ciel-verify-$id/app" "$tree"; then
            complete=1
            break
        fi
        sleep 0.3
    done
    [[ -n "$complete" ]] ||
        fail "file-search: no complete snapshot after typing \"readme\" lists the README, so it cannot prove that no node_modules README shows."
    ! grep -qF node_modules "$tree" || fail "file-search: typing \"readme\" listed a README under node_modules."
    shot_window file-search-readme Ciel >/dev/null
    step "file-search: typing \"readme\" lists README in ~/Developer/ciel-verify-$id/app $((found - begin)) ms after the last key, and no node_modules README"
    journey_file_search_relaunch "$id"
    rm -rf "$readme_root"
    step "file-search: removed $readme_root"
    readme_root=""
}

journey_file_search_relaunch() {
    local id="$1" pid word later line
    pid="$(ciel_pid)" || fail "file-search: no Ciel instance from this script is running."
    osa -e 'on run argv' -e 'tell application id (item 1 of argv) to quit' -e 'end run' "$bundle_id" >/dev/null ||
        fail "file-search: Ciel did not take the quit command."
    for _ in {1..40}; do pid_runs "$pid" "$binary" || break; sleep 0.25; done
    ! pid_runs "$pid" "$binary" || fail "file-search: Ciel $pid did not quit within 10 s."
    step "file-search: Ciel $pid quit and saved its index"
    word="cielrelaunch$(date +%s)$$"
    later="$readme_dir/$word.txt"
    printf '%s\n' "$word" >"$later"
    step "file-search: wrote $later while Ciel was not running"
    nohup "$binary" >"$(evidence_dir)/ciel-relaunch.log" 2>&1 3>&- 9>&- &
    printf '%s\n' "$!" >"$pid_file"
    disown
    wait_for 'Search apps and commands' 15 || fail "file-search: Ciel did not open its launcher after the relaunch."
    line="$(index_line 'replayed|walked' ciel-relaunch.log 180)" ||
        fail "file-search: the relaunch log has no catch-up line. See $(evidence_dir)/ciel-relaunch.log."
    step "file-search: after the relaunch, $line"
    type_text "$word"
    wait_for "AXCell description=\"$word\\.txt, ~/Developer/ciel-verify-$id/app\"" 15 ||
        fail_with_evidence file-search-relaunch-missing \
            "file-search: after the relaunch, typing \"$word\" showed no row for the file written while Ciel was not running."
    shot_window file-search-relaunch Ciel >/dev/null
    step "file-search: after the relaunch, typing \"$word\" lists the file written while Ciel was not running"
}

textedit_document() {
    local url
    url="$(osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'return value of attribute "AXDocument" of front window' -e 'end tell' -e 'end run' "$1" 2>/dev/null)" || return 1
    perl -e '$_ = shift; s{^file://(localhost)?}{} or exit 1; s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge; print' "$url"
}

journey_file_search() {
    local pid="" comm document="" typed tree complete="" line
    spotlight_state
    line="$(index_line 'walked|replayed' ciel.log 180)" ||
        fail "file-search: Ciel wrote no first index line within 180 s. See $(evidence_dir)/ciel.log."
    step "file-search: at launch, $line"
    file_fixture "$(basename "$(evidence_dir)")"
    for _ in {1..20}; do
        [[ -z "$(app_pid TextEdit)" ]] && break
        sleep 0.25
    done
    [[ -z "$(app_pid TextEdit)" ]] ||
        fail "file-search: TextEdit is already running, so the journey cannot prove that Return opens the file. Quit TextEdit first."
    reopen_launcher file-search
    typed="not ${fixture_word:0:${#fixture_word}-2}"
    type_text "$typed"
    wait_for "AXCell description=\"$fixture_word notes\\.txt, ~/Ciel Verify " 15 ||
        fail_with_evidence file-search-missing "file-search: typing \"$typed\" showed no $fixture_name row."
    tree="$(evidence_dir)/file-search.ax.txt"
    for _ in {1..10}; do
        snapshot file-search >/dev/null
        if ! grep -q 'AXReadError' "$tree" && grep -qF "$fixture_word notes.txt" "$tree"; then
            complete=1
            break
        fi
        sleep 0.3
    done
    [[ -n "$complete" ]] ||
        fail "file-search: no complete snapshot after typing \"$typed\" lists $fixture_name, so it cannot prove the decoy is absent."
    ! grep -qF "$fixture_word draft.txt" "$tree" ||
        fail "file-search: typing \"$typed\" listed the decoy $fixture_word draft.txt, which has no word that starts with not."
    shot_window file-search Ciel >/dev/null
    step "file-search: typing \"$typed\" lists $fixture_name with its folder, and not the decoy"
    [[ -z "$(app_pid TextEdit)" ]] || fail "file-search: TextEdit started before Return, so the journey cannot prove that Return opens the file."
    press return
    for _ in {1..40}; do
        pid="$(app_pid TextEdit)"
        [[ -n "$pid" ]] && break
        sleep 0.25
    done
    [[ -n "$pid" ]] || fail "file-search: Return did not start TextEdit."
    comm="$(ps -p "$pid" -o comm=)"
    printf '%s\t%s\n' "$pid" "$comm" >>"$started_file"
    wait_gone 'Search apps and commands' 5 || fail "file-search: Return did not close the launcher."
    step "file-search: Return opens TextEdit (pid $pid) and closes the launcher"
    for _ in {1..40}; do
        document="$(textedit_document "$pid")" || document=""
        [[ "$document" == "$fixture_file" ]] && break
        sleep 0.25
    done
    printf '%s\n' "$document" >"$(evidence_dir)/file-search.document.txt"
    [[ "$document" == "$fixture_file" ]] || fail "file-search: TextEdit shows the document \"$document\", not $fixture_file."
    step "file-search: TextEdit shows the document $fixture_file"
    if pid_runs "$pid" "$comm"; then kill -TERM "$pid" 2>/dev/null || true; fi
    step "file-search: stopped TextEdit $pid, and kept $fixture_dir"
    journey_file_search_readme
}

window_frame() {
    osa -l JavaScript "$here/window-frame.js" "$@"
}

journey_window_commands() {
    local name="ciel-verify-$$-$RANDOM" dir frame="" got=0 screen
    dir="$run_dir/$name"
    rm -rf "$run_dir"/ciel-verify-*
    mkdir -p "$dir"
    press escape
    wait_gone 'Search apps and commands' 5 || fail "window-commands: Escape did not close the launcher."
    printf '%s\n' "$dir" >"$finder_file"
    osa -e 'on run argv' -e 'tell application "Finder"' -e 'set w to make new Finder window to (POSIX file (item 1 of argv))' \
        -e 'set bounds of w to {120, 160, 820, 660}' -e 'activate' -e 'end tell' -e 'end run' "$dir" >/dev/null ||
        fail "window-commands: Finder did not open a 700 x 500 window on $dir."
    for _ in {1..20}; do
        if frame="$(window_frame Finder "$name" 2>/dev/null)"; then got=1 && break; fi
        sleep 0.25
    done
    [[ $got -eq 1 ]] || fail "window-commands: cannot read the frame of the Finder window $name."
    printf 'before\n%s\n' "$frame" >"$(evidence_dir)/window-commands.frame.txt"
    grep -q '^layout none$' <<<"$frame" || fail "window-commands: the Finder window starts in a window command layout: $frame"
    screen="$(sed -n 's/^screen //p' <<<"$frame")"
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "window-commands: Control-Option-Space did not open the launcher."
    type_text "left half"
    wait_for 'AXCell description="Left Half, ' 5 || fail "window-commands: typing \"left half\" showed no Left Half row."
    press return
    wait_gone 'Search apps and commands' 5 || fail "window-commands: Return did not close the launcher."
    for _ in {1..20}; do
        frame="$(window_frame Finder "$name" "$screen")" || fail "window-commands: cannot read the frame of the Finder window $name."
        grep -q '^layout left-half$' <<<"$frame" && break
        sleep 0.25
    done
    printf 'after\n%s\n' "$frame" >>"$(evidence_dir)/window-commands.frame.txt"
    shot window-commands >/dev/null
    grep -q '^layout left-half$' <<<"$frame" || fail "window-commands: the Finder window is not on the left half: $frame"
    step "window-commands: Left Half moves the front Finder window from 700 x 500 to the left half of screen $screen, where it started"
    run_window_command maximize Maximize "$name" "$screen" '^layout maximized$'
    step "window-commands: Maximize fills the visible area of screen $screen with the Finder window"
    run_window_command "restore previous size" "Restore Previous Size" "$name" "$screen" '^layout left-half$'
    step "window-commands: Restore Previous Size puts the Finder window back on the left half"
    local command query title layout
    for command in "Right Half:right-half" "First Three Fourths:first-three-fourths" "Last Three Fourths:last-three-fourths" \
        "Center Three Fourths:center-three-fourths" "Almost Maximize:almost-maximized" "Top Half:top-half" "Bottom Half:bottom-half" \
        "Top Left Quarter:top-left" "Top Right Quarter:top-right" "Bottom Left Quarter:bottom-left" "Bottom Right Quarter:bottom-right"; do
        title="${command%%:*}"
        layout="${command#*:}"
        query="$(tr '[:upper:]' '[:lower:]' <<<"$title")"
        run_window_command "$query" "$title" "$name" "$screen" "^layout $layout\$"
        step "window-commands: $title puts the Finder window in the $layout layout of screen $screen"
    done
    local size
    size="$(window_frame Finder "$name" "$screen" | sed -n 's/^window [^ ]* [^ ]* //p')" ||
        fail "window-commands: cannot read the frame of the Finder window $name."
    run_window_command center Center "$name" "$screen" '^centered yes$'
    frame="$(window_frame Finder "$name" "$screen")" || fail "window-commands: cannot read the frame of the Finder window $name."
    grep -qx "window [^ ]* [^ ]* $size" <<<"$frame" || fail "window-commands: Center changed the Finder window size from $size: $frame"
    step "window-commands: Center moves the Finder window to the middle of screen $screen and keeps its $size size"
    window_shortcut "$name" "$screen"
    window_target_with_no_active_window "$screen"
}

window_shortcut() {
    local name="$1" screen="$2" frame="" recorder='AXButton title="%s" description="Left Half shortcut"'
    menu_item "Window Shortcuts…" ||
        fail_with_evidence window-commands-shortcuts "window-commands: cannot choose Window Shortcuts… in the menu of the menu bar icon."
    wait_for "$(printf "$recorder" 'Set shortcut')" 5 ||
        fail_with_evidence window-commands-shortcuts "window-commands: Window Shortcuts… did not open Ciel Settings on Shortcuts with an empty Left Half shortcut."
    step "window-commands: Window Shortcuts… in the menu of the menu bar icon opens Ciel Settings on Shortcuts"
    click_labeled 'Ciel Settings' 'Left Half shortcut' ||
        fail_with_evidence window-commands-shortcut-set "window-commands: cannot click the Left Half shortcut recorder."
    wait_for "$(printf "$recorder" 'Press shortcut…')" 5 ||
        fail_with_evidence window-commands-shortcut-set "window-commands: a click on the Left Half shortcut recorder did not start a recording."
    press ctrl+opt+cmd+j
    wait_for "$(printf "$recorder" '⌃⌥⌘[Jj]')" 5 ||
        fail_with_evidence window-commands-shortcut-set "window-commands: the Left Half shortcut recorder did not record Control-Option-Command-J."
    snapshot window-commands-shortcut >/dev/null
    step "window-commands: the Left Half shortcut recorder records Control-Option-Command-J"
    close_window 'Ciel Settings'
    wait_gone 'AXWindow title="Ciel Settings"' 5 || fail "window-commands: the close button did not close Ciel Settings."
    osa -e 'on run argv' -e 'tell application "Finder"' -e 'set index of (first Finder window whose name is (item 1 of argv)) to 1' \
        -e 'activate' -e 'end tell' -e 'end run' "$name" >/dev/null || fail "window-commands: cannot bring the Finder window $name to the front."
    frame="$(window_frame Finder "$name" "$screen")" || fail "window-commands: cannot read the frame of the Finder window $name."
    ! grep -q '^layout left-half$' <<<"$frame" || fail "window-commands: the Finder window is on the left half before the shortcut: $frame"
    press ctrl+opt+cmd+j
    for _ in {1..20}; do
        frame="$(window_frame Finder "$name" "$screen")" || fail "window-commands: cannot read the frame of the Finder window $name."
        grep -q '^layout left-half$' <<<"$frame" && break
        sleep 0.25
    done
    printf 'after the Left Half shortcut\n%s\n' "$frame" >>"$(evidence_dir)/window-commands.frame.txt"
    grep -q '^layout left-half$' <<<"$frame" || fail "window-commands: Control-Option-Command-J did not put the Finder window on the left half: $frame"
    step "window-commands: Control-Option-Command-J, set as the Left Half shortcut, puts the Finder window on the left half of screen $screen"
}

frontmost_app() {
    osa -e 'tell application "System Events"' \
        -e 'set frontApp to (first process whose frontmost is true)' \
        -e 'return (unix id of frontApp as text) & ", " & name of frontApp' \
        -e 'end tell'
}

window_target_with_no_active_window() {
    local screen="$1" file name="" pid comm front started=0
    close_finder_window
    file="$run_dir/ciel-verify-$$-$RANDOM.txt"
    printf 'Ciel window target\n' >"$file"
    [[ -n "$(app_pid TextEdit)" ]] || started=1
    open -a TextEdit "$file"
    for _ in {1..40}; do
        name="$(osa -e 'on run argv' -e 'tell application "System Events" to tell process "TextEdit"' \
            -e 'get name of first window whose name contains (item 1 of argv)' -e 'end tell' -e 'end run' \
            "$(basename "$file" .txt)" 2>/dev/null)" && break
        sleep 0.25
    done
    [[ -n "$name" ]] || fail "window-commands: TextEdit opened no window for $file."
    if [[ $started -eq 1 ]]; then
        pid="$(app_pid TextEdit)"
        comm="$(ps -p "$pid" -o comm=)"
        printf '%s\t%s\n' "$pid" "$comm" >>"$started_file"
    fi
    osa -e 'on run argv' -e 'tell application "System Events" to tell window (item 1 of argv) of process "TextEdit"' \
        -e 'set position to {120, 160}' -e 'set size to {700, 500}' -e 'end tell' -e 'end run' "$name" >/dev/null ||
        fail "window-commands: cannot move the TextEdit window $name."
    osa -e 'tell application "Finder" to activate' >/dev/null
    for _ in {1..20}; do
        front="$(frontmost_app)"
        [[ "$front" == *", Finder" ]] && break
        sleep 0.25
    done
    [[ "$front" == *", Finder" ]] || fail "window-commands: Finder did not become the active app, $front is."
    [[ "$(osa -e 'tell application "System Events" to count windows of process "Finder"')" == 0 ]] ||
        fail "window-commands: Finder still has a window, so it is not an active app with no window."
    run_window_command "right half" "Right Half" "$name" "$screen" '^layout right-half$' TextEdit
    step "window-commands: Right Half moves the TextEdit window in front while Finder is the active app with no window"
}

window_diagnostics() {
    printf 'active app: %s\n' "$(frontmost_app)"
    local attribute
    for attribute in AXFocusedWindow AXMainWindow; do
        osa -e 'on run argv' -e 'tell application "System Events" to tell process "Finder"' -e 'try' \
            -e 'set found to value of attribute (item 1 of argv)' \
            -e 'if found is missing value then return "Finder " & (item 1 of argv) & ": none"' \
            -e 'return "Finder " & (item 1 of argv) & ": " & (role of found) & " " & (name of found)' \
            -e 'on error message' -e 'return "Finder " & (item 1 of argv) & ": error " & message' \
            -e 'end try' -e 'end tell' -e 'end run' "$attribute" || true
    done
    osa -l JavaScript -e 'ObjC.import("CoreGraphics")' \
        -e 'const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0))) || []' \
        -e 'list.slice(0, 15).map(w => ["window", w.kCGWindowOwnerPID, w.kCGWindowOwnerName, w.kCGWindowLayer,' \
        -e '  w.kCGWindowAlpha, JSON.stringify(w.kCGWindowBounds)].join(" ")).join("\n")' || true
}

run_window_command() {
    local query="$1" title="$2" name="$3" screen="$4" expected="$5" owner="${6:-Finder}" frame=""
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "window-commands: Control-Option-Space did not open the launcher."
    type_text "$query"
    wait_for "AXCell description=\"$title, " 5 || fail "window-commands: typing \"$query\" showed no $title row."
    press return
    wait_gone 'Search apps and commands' 5 || fail "window-commands: Return on $title did not close the launcher."
    [[ "$owner" == Finder ]] || snapshot "window-commands-${query// /-}-after" | grep -o 'value="[^"]*"' || true
    for _ in {1..20}; do
        frame="$(window_frame "$owner" "$name" "$screen")" || fail "window-commands: cannot read the frame of the $owner window $name."
        grep -q "$expected" <<<"$frame" && break
        sleep 0.25
    done
    printf 'after %s\n%s\n' "$title" "$frame" >>"$(evidence_dir)/window-commands.frame.txt"
    if ! grep -q "$expected" <<<"$frame"; then
        snapshot "window-commands-${query// /-}-failed" | grep -o 'value="[^"]*"' || true
        [[ "$owner" == Finder ]] || window_diagnostics
        fail "window-commands: $title did not give the expected frame: $frame"
    fi
}

plist_value() { /usr/libexec/PlistBuddy -c "Print $1" "$app/Contents/Info.plist"; }

journey_settings() {
    local recorder='AXButton title="⌃⌥Space" description="Launcher shortcut"'
    press cmd+comma
    wait_for 'AXWindow title="Ciel Settings"' 5 || fail "settings: Command-Comma in the launcher did not open Ciel Settings."
    wait_for 'Keyboard Guide…' 5 || fail "settings: Ciel Settings does not open on General with the Keyboard Guide… button."
    snapshot settings >/dev/null
    shot settings >/dev/null
    step "settings: Command-Comma opens Ciel Settings on General"
    ! grep -qE '^ *AXButton title="(Launch at login|Search files|Meaning search)"' "$(evidence_dir)/settings.ax.txt" ||
        fail "settings: a switch name is a second accessibility element next to its switch."
    step "settings: each switch name is part of its switch, not a second button"
    local version commit
    version="$(plist_value CFBundleShortVersionString) ($(plist_value CFBundleVersion))"
    if [[ "$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" == "$(cd "$repo" && pwd -P)" ]] &&
        commit="$(git -C "$repo" rev-parse -q --verify --short=7 'HEAD^{commit}')"; then
        version+=" · $commit"
    fi
    awk '/^AXWindow/ { inside = /title="Ciel Settings"/ } inside' "$(evidence_dir)/settings.ax.txt" | grep -qF "value=\"$version\"" ||
        fail "settings: Ciel Settings does not show $version."
    step "settings: Ciel Settings shows $version"
    close_window 'Ciel Settings'
    wait_gone 'AXWindow title="Ciel Settings"' 5 || fail "settings: the close button did not close Ciel Settings."
    step "settings: the close button closes Ciel Settings"
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "settings: Control-Option-Space did not open the launcher."
    type_text "ciel settings"
    wait_for 'AXCell description="Ciel Settings, ' 5 || fail "settings: typing \"ciel settings\" showed no Ciel Settings row."
    press return
    wait_for 'AXWindow title="Ciel Settings"' 5 || fail "settings: Return on Ciel Settings did not open Ciel Settings."
    wait_gone 'Search apps and commands' 5 || fail "settings: Return on Ciel Settings did not close the launcher."
    step "settings: Return on the Ciel Settings command opens Ciel Settings"
    click_button 'Ciel Settings' 'Keyboard Guide…' ||
        fail_with_evidence settings-guide-missing "settings: cannot click Keyboard Guide… in Ciel Settings."
    wait_for 'AXWindow title="Ciel Keyboard Guide"' 5 ||
        fail_with_evidence settings-guide-missing "settings: Keyboard Guide… did not open Ciel Keyboard Guide."
    wait_for 'value="Change search category"' 5 ||
        fail_with_evidence settings-guide-missing "settings: Ciel Keyboard Guide does not list the Tab key."
    snapshot settings-guide >/dev/null
    shot settings-guide >/dev/null
    close_window 'Ciel Keyboard Guide'
    wait_gone 'AXWindow title="Ciel Keyboard Guide"' 5 || fail "settings: the close button did not close Ciel Keyboard Guide."
    step "settings: Keyboard Guide… opens Ciel Keyboard Guide with the key list, and its close button closes it"
    click_tab 'Ciel Settings' 'Shortcuts' ||
        fail_with_evidence settings-shortcuts-missing "settings: cannot click the Shortcuts section in Ciel Settings."
    wait_for "$recorder" 5 ||
        fail_with_evidence settings-shortcuts-missing "settings: Shortcuts shows no Launcher shortcut recorder set to Control-Option-Space."
    wait_for 'description="Left Half shortcut"' 5 ||
        fail_with_evidence settings-shortcuts-missing "settings: Shortcuts shows no Left Half shortcut row."
    snapshot settings-shortcuts >/dev/null
    awk '/^AXWindow/ { inside = /title="Ciel Settings"/ } inside' "$(evidence_dir)/settings-shortcuts.ax.txt" | grep -qF "$recorder" ||
        fail_with_evidence settings-shortcuts-missing "settings: the Launcher shortcut recorder is not in the Ciel Settings window."
    shot settings-shortcuts >/dev/null
    step "settings: Shortcuts shows the Launcher shortcut recorder set to Control-Option-Space and the Left Half shortcut row"
    click_tab 'Ciel Settings' 'Files' ||
        fail_with_evidence settings-files-missing "settings: cannot click the Files section in Ciel Settings."
    wait_for 'Rebuild Index' 5 ||
        fail_with_evidence settings-files-missing "settings: the Files section does not show Rebuild Index."
    wait_for 'Last searches' 5 ||
        fail_with_evidence settings-files-missing "settings: the Files section does not show Last searches."
    snapshot settings-files >/dev/null
    shot settings-files >/dev/null
    click_tab 'Ciel Settings' 'General' ||
        fail_with_evidence settings-general-missing "settings: cannot click the General section in Ciel Settings."
    wait_for 'Keyboard Guide…' 5 ||
        fail_with_evidence settings-general-missing "settings: the General section does not show the Keyboard Guide… button."
    step "settings: the Files section shows the file index and the last searches, and General comes back"
    click_button 'Ciel Settings' 'About Ciel…' ||
        fail_with_evidence settings-about-missing "settings: cannot click About Ciel… in Ciel Settings."
    wait_for 'AXWindow title="About Ciel"' 5 ||
        fail_with_evidence settings-about-missing "settings: About Ciel… did not open About Ciel."
    snapshot settings-about >/dev/null
    close_window 'About Ciel'
    wait_gone 'AXWindow title="About Ciel"' 5 || fail "settings: the close button did not close About Ciel."
    close_window 'Ciel Settings'
    wait_gone 'AXWindow title="Ciel Settings"' 5 || fail "settings: the close button did not close Ciel Settings."
    step "settings: About Ciel… opens About Ciel, and the close buttons close it and Ciel Settings"
    menu_item "Settings…" || fail_with_evidence settings-menu "settings: cannot choose Settings… in the menu of the menu bar icon."
    wait_for 'AXWindow title="Ciel Settings"' 5 ||
        fail_with_evidence settings-menu "settings: Settings… in the menu of the menu bar icon did not open Ciel Settings."
    snapshot settings-menu >/dev/null
    close_window 'Ciel Settings'
    wait_gone 'AXWindow title="Ciel Settings"' 5 || fail "settings: the close button did not close Ciel Settings."
    step "settings: Settings… in the menu of the menu bar icon opens Ciel Settings"
    menu_item "Keyboard Guide…" || fail_with_evidence settings-menu-guide "settings: cannot choose Keyboard Guide… in the menu of the menu bar icon."
    wait_for 'AXWindow title="Ciel Keyboard Guide"' 5 ||
        fail_with_evidence settings-menu-guide "settings: Keyboard Guide… in the menu of the menu bar icon did not open Ciel Keyboard Guide."
    snapshot settings-menu-guide >/dev/null
    close_window 'Ciel Keyboard Guide'
    wait_gone 'AXWindow title="Ciel Keyboard Guide"' 5 || fail "settings: the close button did not close Ciel Keyboard Guide."
    step "settings: Keyboard Guide… in the menu of the menu bar icon opens Ciel Keyboard Guide"
    menu_item "About Ciel…" || fail_with_evidence settings-menu-about "settings: cannot choose About Ciel… in the menu of the menu bar icon."
    wait_for 'AXWindow title="About Ciel"' 5 ||
        fail_with_evidence settings-menu-about "settings: About Ciel… in the menu of the menu bar icon did not open About Ciel."
    snapshot settings-menu-about >/dev/null
    close_window 'About Ciel'
    wait_gone 'AXWindow title="About Ciel"' 5 || fail "settings: the close button did not close About Ciel."
    step "settings: About Ciel… in the menu of the menu bar icon opens About Ciel"
}

journey_onboarding() {
    wait_for 'Choose a shortcut' 5 || fail "onboarding: the first launch did not ask to choose a shortcut."
    snapshot onboarding >/dev/null
    shot onboarding >/dev/null
    step "onboarding: the first launch opens Set Up Ciel at Choose a shortcut"
    click_button 'Set Up Ciel' 'Continue' ||
        fail_with_evidence onboarding-continue-missing "onboarding: cannot click Continue in Set Up Ciel."
    wait_for 'Search apps and commands|Allow window control' 5 ||
        fail_with_evidence onboarding-continue-missing "onboarding: Continue did not open the launcher or the Allow window control page."
    if ! ax_match 'Search apps and commands'; then
        step "onboarding: Continue opens Allow window control, because the Ciel copy has no Accessibility access"
        click_button 'Set Up Ciel' 'Not Now' ||
            fail_with_evidence onboarding-not-now-missing "onboarding: cannot click Not Now in Set Up Ciel."
        wait_for 'Search apps and commands' 5 || fail_with_evidence onboarding-not-now-missing "onboarding: Not Now did not open the launcher."
    fi
    wait_gone 'AXWindow title="Set Up Ciel"' 5 || fail "onboarding: Set Up Ciel is still open after the launcher opened."
    snapshot onboarding-done >/dev/null
    step "onboarding: finishing Set Up Ciel closes it and opens the launcher"
}

type_names=("Relatório de reunião ação.md" "mentoria-coração.pdf" "Orçamento São João 2027.xlsx")

type_fixture() {
    local name n
    type_dir="$HOME/Ciel Verify type $1"
    mkdir "$type_dir" || fail "typography: cannot make a new $type_dir."
    type_root="$type_dir"
    for name in "${type_names[@]}"; do printf '%s\n' "$name" >"$type_dir/$name"; done
    for n in $(seq -w 1 1200); do : >"$type_dir/Nota $n.txt"; done
    step "typography: wrote ${type_names[*]} and 1200 notes to $type_dir"
}

launcher_rows() {
    local read='return count rows'
    [[ "$1" == selected ]] && read='return description of UI element 1 of (first row whose selected is true)'
    [[ "$1" == first ]] && read='return description of UI element 1 of row 1'
    osa -e 'on run argv' -e 'tell application "System Events" to tell (first process whose unix id is (item 1 of argv as integer))' \
        -e 'tell table 1 of scroll area 1 of window "Ciel"' -e "$read" -e 'end tell' -e 'end tell' -e 'end run' "$(ciel_pid)"
}

launcher_rows_in() {
    awk '
        /AXReadError/ { bad = 1 }
        /^AXWindow / { inside = /^AXWindow title="Ciel" /; windows += inside }
        inside && /^  AXTextField description="Search apps and commands"/ { field++ }
        inside && /^ +AXRow( |$)/ { rows++ }
        END { if (bad || windows != 1 || field != 1) exit 1; print rows + 0 }
    ' "$1"
}

first_app_row_font() {
    local first line
    first="$(launcher_rows first)" || first=""
    [[ "$first" == *", Application" ]] || { printf 'the first row is "%s", not an app\n' "$first"; return 1; }
    line="$(log_line 'type drawn: first app row ' "${2:-10}" "$1")" || { printf 'Ciel wrote no type drawn line for the first app row after the query\n'; return 1; }
    [[ "$line" == "$first: Mona Sans VF 16 pt"* ]] || { printf 'the first app row is "%s", and the last line is: %s\n' "$first" "$line"; return 1; }
    printf '%s\n' "${line#"$first: "}"
}

launcher_rows_now() {
    local rows
    for _ in 1 2 3 4 5; do
        if snapshot "$1" >/dev/null && rows="$(launcher_rows_in "$(evidence_dir)/$1.ax.txt")"; then
            printf '%s\n' "$rows"
            return 0
        fi
        sleep 0.3
    done
    return 1
}

log_count() {
    wc -l <"$(evidence_dir)/ciel.log" | tr -d ' '
}

log_line() {
    local prefix="$1" line="" end=$((SECONDS + $2)) after="${3:-0}"
    while ((SECONDS <= end)); do
        line="$(tail -n +$((after + 1)) "$(evidence_dir)/ciel.log" | grep -F "Ciel: $prefix" | tail -1)" && break
        sleep 0.25
    done
    [[ -n "$line" ]] && printf '%s\n' "${line#*Ciel: "$prefix"}"
}

journey_typography() {
    local shown="~/${type_dir#"$HOME"/}" faces line name rows selected n before font
    faces="voice Mona Sans VF, number Mona Sans VF, body Mona Sans VF, key Mona Sans VF, heading Mona Sans VF, mono Mona Sans Mono VF"
    line="$(log_line 'type faces: ' 15)" ||
        fail "typography: Ciel wrote no type faces line within 15 s. See $(evidence_dir)/ciel.log."
    [[ "$line" == "$faces" ]] || fail "typography: Ciel does not draw each role in Mona Sans: $line"
    step "typography: at launch, Ciel draws $line"
    line="$(index_line 'walked|replayed' ciel.log 180)" ||
        fail "typography: Ciel wrote no first index line within 180 s. See $(evidence_dir)/ciel.log."
    step "typography: Ciel indexed the fixture: $line"
    reopen_launcher typography
    before="$(log_count)"
    type_text "ao"
    for name in "${type_names[@]}"; do
        wait_for "AXCell description=\"${name//./\\.}, $shown\"" 30 ||
            fail_with_evidence typography-files "typography: typing \"ao\" showed no $name row."
    done
    snapshot typography-launcher >/dev/null
    rows="$(launcher_rows count)" || fail_with_evidence typography-files "typography: cannot count the launcher rows."
    shot_window typography-launcher-apps Ciel >/dev/null
    font="$(first_app_row_font "$before")" ||
        fail_with_evidence typography-files "typography: typing \"ao\" does not show the first app row in Mona Sans VF at 16 pt: $font. See $(evidence_dir)/ciel.log."
    step "typography: the first row of \"ao\", an app, draws in $font"
    for ((n = 1; n < rows; n++)); do press down; done
    selected="$(launcher_rows selected)" || selected=""
    [[ "$selected" == *", $shown" ]] ||
        fail_with_evidence typography-files "typography: Down to the last of $rows rows selected \"$selected\", not a file row."
    shot_window typography-launcher-files Ciel >/dev/null
    step "typography: typing \"ao\" lists $rows rows with ${type_names[*]}, and Down to the last row selects a file row"
    before="$(log_count)"
    press cmd+comma
    wait_for 'Keyboard Guide…' 5 || fail "typography: Command-Comma did not open Ciel Settings on General."
    shot_window typography-settings-general 'Ciel Settings' >/dev/null
    click_tab 'Ciel Settings' 'Files' ||
        fail_with_evidence typography-settings-files "typography: cannot click the Files section in Ciel Settings."
    wait_for 'Rebuild Index' 5 ||
        fail_with_evidence typography-settings-files "typography: the Files section does not show Rebuild Index."
    shot_window typography-settings-files 'Ciel Settings' >/dev/null
    # WARNING: Settings lays out Files when it opens on General. Read only the lines from after Command-Comma.
    line="$(log_line 'type drawn: files count ' 10 "$before")" ||
        fail "typography: Ciel wrote no type drawn line for the Files count after Command-Comma. See $(evidence_dir)/ciel.log."
    [[ "$line" == "Mona Sans VF "*" wdth 125 wght 300" ]] ||
        fail "typography: Settings Files does not draw the count in Mona Sans VF at wdth 125 wght 300: $line"
    step "typography: Settings Files draws the files count in $line"
    close_window 'Ciel Settings'
    wait_gone 'AXWindow title="Ciel Settings"' 5 || fail "typography: the close button did not close Ciel Settings."
}

journey_whats_new() {
    local version row rows selected labeled
    version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
    row="AXCell description=\"What's New in Ciel ${version//./\\.}\""
    step "whats-new: the update to $version opens What's New in Ciel at launch"
    close_window "What's New in Ciel"
    wait_gone "AXWindow title=\"What's New in Ciel\"" 5 || fail "whats-new: the close button did not close What's New in Ciel."
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "whats-new: Control-Option-Space did not open the launcher."
    wait_for "$row" 5 || fail_with_evidence whats-new-launcher "whats-new: the empty launcher does not offer What's New in Ciel $version."
    rows="$(launcher_rows count)" || fail_with_evidence whats-new-launcher "whats-new: cannot count the launcher rows."
    selected="$(launcher_rows selected)" || selected=""
    [[ "$rows" == 1 && "$selected" == "What's New in Ciel $version" ]] ||
        fail_with_evidence whats-new-launcher "whats-new: the empty launcher lists $rows rows and selects \"$selected\", not only What's New."
    snapshot whats-new-launcher >/dev/null
    labeled="$(grep -cF "What's New in Ciel $version" "$(evidence_dir)/whats-new-launcher.ax.txt")" || labeled=0
    if [[ "$labeled" != 1 ]] || ! grep -qE "^ *$row\$" "$(evidence_dir)/whats-new-launcher.ax.txt"; then
        fail_with_evidence whats-new-launcher "whats-new: the launcher tree names What's New in Ciel $version on $labeled elements, not once on its cell."
    fi
    shot_window whats-new-launcher Ciel >/dev/null
    step "whats-new: the empty launcher lists one row, What's New in Ciel $version, and selects it"
    press return
    wait_for "AXWindow title=\"What's New in Ciel\"" 10 ||
        fail_with_evidence whats-new-window "whats-new: Return on the row did not open What's New in Ciel."
    wait_gone 'Search apps and commands' 5 || fail "whats-new: Return on the row did not close the launcher."
    snapshot whats-new-window >/dev/null
    shot_window whats-new-window "What's New in Ciel" >/dev/null
    step "whats-new: Return opens What's New in Ciel and closes the launcher"
    close_window "What's New in Ciel"
    wait_gone "AXWindow title=\"What's New in Ciel\"" 5 || fail "whats-new: the close button did not close What's New in Ciel."
    press ctrl+opt+space
    wait_for 'Search apps and commands' 5 || fail "whats-new: Control-Option-Space did not open the launcher."
    wait_gone "$row" 5 || fail_with_evidence whats-new-gone "whats-new: the launcher still offers What's New after it was opened from there."
    # WARNING: an empty launcher has no scroll area, so count the rows in a complete tree, not with launcher_rows.
    rows="$(launcher_rows_now whats-new-gone)" ||
        fail_with_evidence whats-new-gone "whats-new: 5 reads of the launcher tree failed, were not complete or had no search field."
    [[ "$rows" == 0 ]] || fail_with_evidence whats-new-gone "whats-new: the empty launcher lists $rows rows after What's New was opened, not 0."
    shot_window whats-new-gone Ciel >/dev/null
    step "whats-new: after that, the empty launcher lists 0 rows and no longer offers What's New"
    press escape
    wait_gone 'Search apps and commands' 5 || fail "whats-new: Escape did not close the launcher."
}

journey() {
    local feature="$1"
    case "$feature" in
    launcher-search | open-app | file-search | window-commands | settings | onboarding | typography | whats-new) ;;
    all)
        for name in launcher-search open-app file-search window-commands settings onboarding typography whats-new; do
            "$0" journey "$name"
        done
        return
        ;;
    *) fail "journey: unknown feature $feature" ;;
    esac
    case "$feature" in
    onboarding) launch --fresh ;;
    typography) launch typography ;;
    whats-new) launch whats-new ;;
    *) launch ;;
    esac
    doctor
    "journey_${feature//-/_}"
    printf 'PASS %s, evidence in %s\n' "$feature" "$(evidence_dir)"
}

[[ $# -ge 1 ]] || usage
command="$1"
shift
case "$command" in
launch)
    [[ $# -eq 0 || ($# -eq 1 && "$1" == --fresh) ]] || usage
    launch "$@"
    owned=0
    ;;
doctor) doctor ;;
press) [[ $# -eq 1 ]] || usage; press "$1" ;;
close) [[ $# -eq 1 ]] || usage; close_window "$1" ;;
click) [[ $# -eq 2 ]] || usage; click_button "$1" "$2" ;;
tab) [[ $# -eq 2 ]] || usage; click_tab "$1" "$2" ;;
type) [[ $# -eq 1 ]] || usage; type_text "$1" ;;
menu) [[ $# -eq 1 ]] || usage; menu_item "$1" ;;
open-again) [[ $# -eq 0 ]] || usage; open_again ;;
click-row) [[ $# -eq 1 ]] || usage; click_row "$1" ;;
click-labeled) [[ $# -eq 2 ]] || usage; click_labeled "$1" "$2" ;;
snapshot) [[ $# -eq 1 ]] || usage; snapshot "$1" ;;
shot) [[ $# -eq 1 ]] || usage; shot "$1" ;;
fixture)
    [[ $# -eq 1 && "$1" == file-search ]] || usage
    file_fixture "$(date -u +%Y%m%dT%H%M%SZ)-$$"
    printf 'word %s\nfile %s\n' "$fixture_word" "$fixture_file"
    ;;
wait-for) [[ $# -ge 1 ]] || usage; wait_for "$@" || fail "wait-for: no match for $1" ;;
wait-gone) [[ $# -ge 1 ]] || usage; wait_gone "$@" || fail "wait-gone: $1 still matches, or the tree cannot be read" ;;
journey) [[ $# -eq 1 ]] || usage; journey "$1" ;;
cleanup)
    take_lock cleanup
    cleanup
    ;;
*) usage ;;
esac
