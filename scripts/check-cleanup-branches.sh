#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
here="$PWD"

# WARNING: a hook sets GIT_DIR and other git variables, which would point the scratch repo at the real one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-cleanup-branches.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
work="$scratch/work"
remote="$scratch/remote.git"
scratch_git() { git -C "$work" "$@"; }
commit() {
    printf '%s\n' "$1" >"$work/$1"
    scratch_git add "$1"
    scratch_git commit -q -m "$1"
    scratch_git rev-parse HEAD
}
tip() { scratch_git rev-parse "$1"; }

mkdir "$scratch/bin"
cat >"$scratch/bin/gh" <<'GH'
#!/bin/bash
set -euo pipefail
arg() { local name=$1; shift; while [[ $# -gt 0 ]]; do [[ "$1" != "$name" ]] || { echo "$2"; return; }; shift; done; }
expr="$(arg --jq "$@")"
case "$1 $2" in
"repo view")
    printf '{"url":"https://github.com/owner/repo","isFork":%s,"defaultBranchRef":{"name":"main"}}\n' "${FORK:-false}" | jq -r "$expr"
    ;;
"pr list")
    [[ "$(arg --repo "$@")" == github.com/owner/repo ]] || { echo "fake gh: unexpected $*" >&2; exit 1; }
    jq -r --arg s "$(arg --state "$@")" --arg h "$(arg --head "$@")" --arg b "$(arg --base "$@")" \
        "[.[] | select(\$s == \"all\" or (.state | ascii_downcase) == \$s) | select(\$h == \"\" or .headRefName == \$h)
        | select(\$b == \"\" or .baseRefName == \$b)] | $expr" "$PRS"
    ;;
"api --hostname")
    number="$(sed -n 's|.* repos/owner/repo/issues/\([0-9][0-9]*\)/events .*|\1|p' <<<"$*")"
    [[ "$3" == github.com && -n "$number" ]] || { echo "fake gh: unexpected $*" >&2; exit 1; }
    jq -c --arg n "$number" '.[$n] // []' "$EVENTS" | jq -r "$expr"
    ;;
*) echo "fake gh: unexpected $*" >&2; exit 1 ;;
esac
GH
chmod +x "$scratch/bin/gh"

git init -q --bare -b main "$remote"
git init -q -b main "$work"
scratch_git config user.name check
scratch_git config user.email check@example.test
scratch_git config commit.gpgsign false
scratch_git config core.hooksPath /dev/null
commit start >/dev/null
for branch in merged-in-main open-head stack-base stack-top lx-t3/spike came-back no-pr feature; do
    scratch_git branch "$branch"
done
scratch_git checkout -q -b squashed main
commit squashed >/dev/null
scratch_git checkout -q -b pushed-after-merge main
after_merge="$(commit pushed-after-merge)"
commit pushed-after-merge-more >/dev/null
scratch_git checkout -q -b unmerged main
commit unmerged >/dev/null
scratch_git checkout -q -b into-feature feature
commit into-feature >/dev/null
scratch_git checkout -q feature
scratch_git merge -q --squash into-feature >/dev/null
scratch_git commit -q -m "into-feature (#9)"
scratch_git checkout -q main
scratch_git merge -q --squash squashed >/dev/null
scratch_git commit -q -m "squashed (#1)"
scratch_git remote add origin "$remote"
scratch_git push -q origin --all

pr() { printf '{"headRefName":"%s","headRefOid":"%s","state":"%s","baseRefName":"%s","mergeCommit":%s}' "$1" "$2" "$3" "${4:-main}" "${5:-null}"; }
jq -s 'to_entries | map(.value + {number: (.key + 1), isCrossRepository: false})' >"$scratch/prs.json" <<JSON
$(pr squashed "$(tip squashed)" MERGED main "{\"oid\":\"$(tip main)\"}")
$(pr merged-in-main "$(tip merged-in-main)" CLOSED)
$(pr unmerged "$(tip unmerged)" CLOSED)
$(pr open-head "$(tip open-head)" OPEN)
$(pr stack-base "$(tip stack-base)" MERGED)
$(pr stack-top "$(tip stack-top)" OPEN stack-base)
$(pr lx-t3/spike "$(tip lx-t3/spike)" MERGED)
$(pr came-back "$(tip came-back)" MERGED)
$(pr pushed-after-merge "$after_merge" MERGED)
$(pr into-feature "$(tip into-feature)" MERGED feature "{\"oid\":\"$(tip feature)\"}")
JSON
came_back="$(jq -r '.[] | select(.headRefName == "came-back") | .number' "$scratch/prs.json")"
printf '{"%s":[{"event":"head_ref_deleted"}],"1":[{"event":"head_ref_deleted"},{"event":"reopened"}]}\n' "$came_back" >"$scratch/events.json"

cleanup() {
    (cd "$work" && PRS="$scratch/prs.json" EVENTS="$scratch/events.json" PATH="$scratch/bin:$PATH" \
        bash "$here/scripts/cleanup-branches.sh" "$@" 2>&1)
}
branches() { git -C "$remote" for-each-ref --format='%(refname:lstrip=2)' refs/heads | sort; }
fail() {
    printf 'check-cleanup-branches: %s\nGot (exit %s):\n%s\n' "$1" "$status" "$got" >&2
    exit 1
}

all="$(branches)"
want="back came-back
merged merged-in-main
merged squashed
nopr feature
nopr no-pr
nopr pushed-after-merge
open open-head
open stack-base
open stack-top
t3 lx-t3/spike
unmerged into-feature
unmerged unmerged"
status=0
got="$(cleanup)" || status=$?
[[ "$status" -eq 0 && "$(cut -d' ' -f1,2 <<<"$got" | sort)" == "$want" ]] ||
    fail "a list run must list each branch as below, with a PR merged into feature as unmerged and an lx-t3/ branch as t3:
$want"
[[ "$(branches)" == "$all" ]] || fail "a list run deleted a branch"

status=0
got="$(FORK=true cleanup --delete)" || status=$?
[[ "$status" -ne 0 && "$(branches)" == "$all" ]] || fail "--delete in a fork must fail and delete nothing"

status=0
got="$(cleanup --delete)" || status=$?
[[ "$status" -eq 0 && "$got" == *"deleted merged-in-main"* && "$got" == *"deleted squashed"* ]] ||
    fail "--delete must delete the merged branches merged-in-main and squashed"
want="$(grep -vx -e merged-in-main -e squashed <<<"$all")"
[[ "$(branches)" == "$want" ]] ||
    fail "--delete must keep every branch that is not merged, and only those. Expected branches:
$want
Remote branches:
$(branches)"
