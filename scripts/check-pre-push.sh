#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
here="$PWD"

# WARNING: the pre-push hook gives check-fast GIT_NO_REPLACE_OBJECTS and GIT_GRAFT_FILE, so the test of the history guards below would pass even when the hook under test sets none.
unset $(git rev-parse --local-env-vars)
# WARNING: a caller can run this test inside a check slot, so the test drops that slot and uses slots of its own.
unset CHECKS_LOCK_HELD
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-pre-push.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
work="$scratch/work"
failures=0
scratch_git() {
    git -C "$work" "$@"
}
commit() {
    printf '%s\n' "$2" >"$work/$1"
    scratch_git add -A
    scratch_git commit -q -m "chore: $1"
    scratch_git rev-parse HEAD
}

mkdir "$scratch/bin"
cat >"$scratch/bin/gitleaks" <<'GITLEAKS'
#!/bin/bash
set -euo pipefail
set -f
echo "held=${CHECKS_LOCK_HELD:-}" >>"$CHECK_LOG.scan"
opts=
debug=
previous=
for arg in "$@"; do
    case "$arg" in
    --log-opts=*) opts="${arg#--log-opts=}" ;;
    esac
    [[ "$previous $arg" != "--log-level debug" ]] || debug=1
    previous=$arg
done
case "${GITLEAKS_MODE:-}" in
err)
    echo "5:00PM ERR [git] fatal: bad object"
    echo "5:00PM INF no leaks found"
    exit 0
    ;;
partial)
    echo "5:00PM WRN partial scan completed"
    echo "5:00PM INF no leaks found"
    exit 0
    ;;
aborted)
    [[ -z "$debug" ]] || echo "5:00PM DBG command aborted"
    echo "5:00PM INF no leaks found"
    exit 0
    ;;
esac
if git log -p $opts | grep FAKE-SECRET-MARKER >/dev/null; then
    echo "5:00PM WRN leaks found: 1"
    exit 1
fi
echo "5:00PM INF no leaks found"
GITLEAKS
chmod +x "$scratch/bin/gitleaks"

git init -q --bare "$scratch/remote.git"
git init -q -b main "$work"
scratch_git config user.name check
scratch_git config user.email check@example.test
scratch_git config commit.gpgsign false
scratch_git config tag.gpgsign false
scratch_git config core.hooksPath .githooks
scratch_git remote add origin "$scratch/remote.git"
mkdir -p "$work/.githooks" "$work/scripts/lint"
cp .githooks/pre-push "$work/.githooks/"
cp scripts/lint/check-commits.sh "$work/scripts/lint/"
cp scripts/scan-secrets.sh scripts/checks-lock.sh "$work/scripts/"
printf '#!/bin/bash\ngit rev-parse HEAD >>"$CHECK_LOG"\nenv | grep -E "^GIT_(NO_REPLACE_OBJECTS|GRAFT_FILE)=" | sort >>"$CHECK_LOG.env"\necho "held=${CHECKS_LOCK_HELD:-}" >>"$CHECK_LOG.lock"\n[ -z "${CHECK_SWITCH:-}" ] || git -C "$CHECK_SWITCH" checkout -q --detach HEAD^\n[ -z "${CHECK_DIRTY:-}" ] || echo changed >>"$CHECK_DIRTY/scripts/check-fast.sh"\n' >"$work/scripts/check-fast.sh"
# WARNING: a hook that takes a check slot again would wait for the busy slot below, so the wait has a short limit and the push then fails. The empty proc folder skips the memory and load gates of the host.
mkdir "$scratch/proc"
export CHECKS_LOCK_DIR="$scratch/locks" CHECKS_LOCK_SLOTS=1 CHECKS_LOCK_MAX_WAIT=5 CHECKS_LOCK_PROC_DIR="$scratch/proc"
printf '#!/bin/bash\n' >"$work/scripts/lint/lint-comments.sh"
printf '.build/\n' >"$work/.gitignore"
check_log="$scratch/check.log"

expect() {
    local want="$1" name="$2" text="$3" output status=0
    shift 3
    : >"$check_log"
    output="$(cd "$work" && CHECK_LOG="$check_log" PATH="$scratch/bin:$PATH" git push -q origin "$@" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}
expect_checked() {
    local name="$1" want="$2"
    if [[ "$(cat "$check_log")" != "$want" ]]; then
        printf 'FAIL %s: check-fast ran on "%s", expected "%s"\n' "$name" "$(cat "$check_log")" "$want"
        failures=$((failures + 1))
    fi
}

commit start start >/dev/null
scratch_git -c core.hooksPath=/dev/null push -q origin main
scratch_git fetch -q origin
pushed="$(commit pushed pushed)"
if command -v flock >/dev/null; then
    mkdir -p "$CHECKS_LOCK_DIR"
    exec 9>"$CHECKS_LOCK_DIR/slot-0"
    if ! flock -n 9; then
        printf 'FAIL the test could not take slot-0\n'
        failures=$((failures + 1))
    fi
fi
expect 0 "a clean push while every check slot is busy" "no leaks found" main
expect_checked "a clean push while every check slot is busy" "$pushed"
exec 9>&-
if [[ "$(sort -u "$check_log.scan")" != "held=" ]]; then
    printf 'FAIL gitleaks ran with "%s", expected held= because the secret scan runs outside a check slot\n' "$(sort -u "$check_log.scan")"
    failures=$((failures + 1))
fi
if [[ "$(cat "$check_log.lock")" != "held=" ]]; then
    printf 'FAIL check-fast ran with "%s", expected held= because check-fast runs outside a check slot\n' "$(cat "$check_log.lock")"
    failures=$((failures + 1))
fi
if [[ "$(cat "$check_log.env")" != $'GIT_GRAFT_FILE=/dev/null/grafts\nGIT_NO_REPLACE_OBJECTS=1' ]]; then
    printf 'FAIL check-fast got the history guards "%s", expected GIT_GRAFT_FILE=/dev/null/grafts and GIT_NO_REPLACE_OBJECTS=1\n' "$(cat "$check_log.env")"
    failures=$((failures + 1))
fi

scratch_git checkout -q -b topic
commit leak FAKE-SECRET-MARKER >/dev/null
scratch_git rm -q leak
scratch_git commit -q -m "chore: drop leak"
scratch_git update-ref refs/remotes/origin/gone HEAD
expect 1 "a tracking ref of a branch that the remote deleted" "leaks found: 1" topic
scratch_git checkout -q main
scratch_git branch -q -D topic
scratch_git update-ref -d refs/remotes/origin/gone

scratch_git checkout -q -b clean
commit clean clean >/dev/null
GITLEAKS_MODE=err expect 1 "a gitleaks ERR line" "did not scan all of the commits" clean
GITLEAKS_MODE=partial expect 1 "a gitleaks partial scan" "did not scan all of the commits" clean
GITLEAKS_MODE=aborted expect 1 "a git log that fails with no error text" "did not scan all of the commits" clean
expect 0 "the same branch with a full scan" "no leaks found" clean
scratch_git checkout -q main

scratch_git checkout -q -b grafted
commit graft-leak FAKE-SECRET-MARKER >/dev/null
scratch_git rm -q graft-leak
scratch_git commit -q -m "chore: drop graft-leak"
printf '%s %s\n' "$(scratch_git rev-parse HEAD)" "$(scratch_git rev-parse main)" >"$(scratch_git rev-parse --path-format=absolute --git-path info/grafts)"
expect 1 "a secret in a commit that a grafts file hides" "leaks found: 1" grafted
rm "$(scratch_git rev-parse --path-format=absolute --git-path info/grafts)"
scratch_git checkout -q main
scratch_git branch -q -D grafted

scratch_git checkout -q -b grafted-tip main^
grafted_tip="$(commit graft-tip FAKE-SECRET-MARKER)"
main_tip="$(scratch_git rev-parse main)"
printf '%s %s %s\n' "$main_tip" "$(scratch_git rev-parse main^)" "$grafted_tip" >"$(scratch_git rev-parse --path-format=absolute --git-path info/grafts)"
expect 1 "a secret in a commit that a grafts file puts under the remote main" "leaks found: 1" grafted-tip
rm "$(scratch_git rev-parse --path-format=absolute --git-path info/grafts)"
scratch_git checkout -q main
scratch_git branch -q -D grafted-tip

blob="$(printf 'blob\n' | scratch_git hash-object -w --stdin)"
expect 1 "a pushed blob" "is not a commit or a tag of a commit" "$blob:refs/tags/blob"

scratch_git tag old main
expect 0 "a tag of commits the remote has" "" refs/tags/old
expect_checked "a tag of commits the remote has" ""

scratch_git checkout -q --detach main
tagged="$(commit tagged tagged)"
scratch_git tag new
scratch_git checkout -q main
expect 0 "a tag of new commits" "no leaks found" refs/tags/new
expect_checked "a tag of new commits" "$tagged"

# WARNING: git gives the hook the refs that the remote has before the new ones, so the check-fast of main runs first, in a detached checkout, and moves the checkout off later before the check-fast of later.
ahead="$(commit ahead ahead)"
scratch_git checkout -q -b later
commit later later >/dev/null
CHECK_SWITCH="$work" expect 1 "the checkout changed before check-fast ran" "the checkout changed to another commit before check-fast ran" main later
expect_checked "the checkout changed before check-fast ran" "$ahead"
scratch_git checkout -q later
CHECK_DIRTY="$work" expect 1 "the working tree changed before check-fast ran" "the working tree changed before check-fast ran" main later
expect_checked "the working tree changed before check-fast ran" "$ahead"
scratch_git checkout -q -- scripts/check-fast.sh
scratch_git checkout -q main

if [[ "$failures" -gt 0 ]]; then
    printf 'check-pre-push: %s cases failed\n' "$failures" >&2
    exit 1
fi
