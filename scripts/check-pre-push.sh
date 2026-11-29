#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
here="$PWD"

# WARNING: a hook sets GIT_DIR and other git variables, which would point the scratch repo at the real one.
unset $(git rev-parse --local-env-vars)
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
opts=
for arg in "$@"; do
    case "$arg" in
    --log-opts=*) opts="${arg#--log-opts=}" ;;
    esac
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
printf '#!/bin/bash\ngit rev-parse HEAD >>"$CHECK_LOG"\n' >"$work/scripts/check-fast.sh"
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
expect 0 "a clean push" "no leaks found" main
expect_checked "a clean push" "$pushed"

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
GITLEAKS_MODE=err expect 1 "a gitleaks ERR line" "did not scan all of the pushed commits" clean
GITLEAKS_MODE=partial expect 1 "a gitleaks partial scan" "did not scan all of the pushed commits" clean
expect 0 "the same branch with a full scan" "no leaks found" clean
scratch_git checkout -q main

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

if [[ "$failures" -gt 0 ]]; then
    printf 'check-pre-push: %s cases failed\n' "$failures" >&2
    exit 1
fi
