#!/usr/bin/env bash
set -euo pipefail
# WARNING: a replace ref or a .git/info/grafts file can make main reach a commit that main does not hold, so the script reads the history without them. git prints a hint for each grafts file that it can open, so the path is one that cannot exist.
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/dev/null/grafts

usage="usage: scripts/cleanup-branches.sh [--delete] [remote]
Lists each branch on the remote as merged, open, nopr, back, unmerged or t3.
With --delete, deletes the merged branches: a branch whose tip the default branch has in its history, or whose tip is
the head of a merged PR whose merge commit the default branch has in its history. It never deletes an unmerged branch
(a closed PR whose tip the default branch does not have, even when the default branch has the same changes from a
cherry-pick), a branch that is the head or the base of an open PR, a branch whose tip is not the head of a closed PR
of this repo (nopr), a branch that came back after GitHub deleted it as the head of its closed PR (back: it can hold
new work at the same sha), or a branch whose name starts with t3/ or the legacy lx-t3/. Only the T3 thread that owns
the branch can delete it. This script deletes nothing in a fork."

delete=0
remote=origin
for arg in "$@"; do
  case $arg in
    --delete) delete=1 ;;
    -h | --help) echo "$usage"; exit 0 ;;
    -*) echo "$usage" >&2; exit 64 ;;
    *) remote=$arg ;;
  esac
done

limit=1000
url=$(git remote get-url "$remote")
push=$(git remote get-url --push --all "$remote")
if [ "$push" != "$url" ]; then
  echo "cleanup-branches: $remote pushes to a different URL than it fetches from, or to more than one, so a delete could hit a different repo" >&2
  exit 1
fi
repo=$(gh repo view "$url" --json url --jq .url)
repo=${repo#https://}
info=$(gh repo view "$repo" --json defaultBranchRef,isFork --jq '"\(.defaultBranchRef.name) \(.isFork)"')
read -r default fork <<<"$info"
if [ "$delete" = 1 ] && [ "$fork" != false ]; then
  echo "cleanup-branches: $repo is a fork, or gh did not say that it is not one. An open PR into its parent can use a branch, and this script reads only the PRs of $repo, so it deletes nothing" >&2
  exit 1
fi
git fetch -q --prune "$remote"
base=refs/remotes/$remote/$default
git rev-parse -q --verify "$base^{commit}" >/dev/null || { echo "cleanup-branches: $base does not exist, so nothing can be checked against it" >&2; exit 1; }
live_default() { git ls-remote --symref "$remote" HEAD | awk '$1 == "ref:" && $3 == "HEAD" { ref = $2 } $1 != "ref:" && $2 == "HEAD" { sha = $1 } END { print ref, sha }'; }
main=$(git rev-parse "$base^{commit}")
live=$(live_default)
if [ "${live%% *}" != "refs/heads/$default" ]; then
  echo "cleanup-branches: the HEAD of $remote names ${live%% *}, not refs/heads/$default that gh gave, so the default branch is not clear. Run it again" >&2
  exit 1
fi
if [ "$live" != "refs/heads/$default $main" ]; then
  echo "cleanup-branches: $base is not at the tip of $default on $remote after the fetch, so the check would use an old $default. Run it again. When it stops again, remove the fetch refspec that skips $default" >&2
  exit 1
fi
full() {
  local newlines=${2//[!$'\n']/}
  if [ -n "$2" ] && [ $((${#newlines} + 1)) -ge "$limit" ]; then
    echo "cleanup-branches: $repo has $limit or more $1 PRs, so this script cannot see them all" >&2
    exit 1
  fi
}
count() { gh pr list --repo "$repo" --state "$1" --limit "$limit" --json number --jq '.[].number'; }
numbers=$(count open)
full open "$numbers"
numbers=$(count all)
full "open or closed" "$numbers"
open=$(gh pr list --repo "$repo" --state open --limit "$limit" --json headRefName,baseRefName --jq '.[] | .headRefName, .baseRefName')
closed=$(gh pr list --repo "$repo" --state all --limit "$limit" --json number,headRefName,headRefOid,isCrossRepository,state --jq '.[] | select((.isCrossRepository | not) and .state != "OPEN") | "\(.headRefName) \(.headRefOid) \(.number)"')
merged=$(gh pr list --repo "$repo" --state merged --limit "$limit" --json headRefName,headRefOid,isCrossRepository,mergeCommit --jq '.[] | select((.isCrossRepository | not) and .mergeCommit != null) | "\(.headRefName) \(.headRefOid) \(.mergeCommit.oid)"')
history=$(git rev-list "$main")
landed=$(awk 'NR == FNR { seen[$1]; next } $3 in seen { print $1, $2 }' <(echo "$history") <(echo "$merged"))

has_line() { [[ $'\n'$2$'\n' == *$'\n'"$1"$'\n'* ]]; }
has_pr() { [[ $'\n'$2 == *$'\n'"$1 "* ]]; }

came_back() {
  local numbers number deletes
  numbers=$(awk -v b="$1" -v t="$2" '$1 "" == b && $2 "" == t { print $3 }' <<<"$closed") || return 2
  [ -n "$numbers" ] || return 2
  for number in $numbers; do
    deletes=$(gh api --hostname "${repo%%/*}" --paginate -X GET "repos/${repo#*/}/issues/$number/events" -f per_page=100 --jq '.[] | select(.event == "head_ref_deleted" or .event == "reopened") | .event' |
      awk '$1 == "reopened" { n = 0 } $1 == "head_ref_deleted" { n++ } END { print n + 0 }') || return 2
    [ "$deletes" = 0 ] || return 0
  done
  return 1
}

classify() {
  local branch=$1 tip=$2 status=0 back=0
  if has_line "$branch" "$open"; then echo open; return; fi
  if ! has_pr "$branch $tip" "$closed"; then echo nopr; return; fi
  came_back "$branch" "$tip" || back=$?
  case $back in
    0) echo back; return ;;
    1) ;;
    *) return 1 ;;
  esac
  if has_line "$branch $tip" "$landed"; then echo merged; return; fi
  git merge-base --is-ancestor "$tip" "$main" || status=$?
  case $status in
    0) echo merged ;;
    1) echo unmerged ;;
    *) return 1 ;;
  esac
}

refs=$(git for-each-ref --format='%(refname:lstrip=3)' "refs/remotes/$remote")
doomed=()
while read -r branch; do
  [[ -z $branch || $branch = HEAD || $branch = "$default" ]] && continue
  tip=$(git rev-parse "refs/remotes/$remote/$branch")
  if [[ $branch == t3/* || $branch == lx-t3/* ]]; then
    echo "t3 $branch $tip"
    continue
  fi
  kind=$(classify "$branch" "$tip") || { echo "cleanup-branches: cannot read the PRs or events of $branch" >&2; exit 1; }
  echo "$kind $branch $tip"
  [ "$kind" = merged ] && doomed+=("$branch $tip")
done <<<"$refs"

[ "$delete" = 1 ] || exit 0
status=0
for entry in ${doomed[@]+"${doomed[@]}"}; do
  branch=${entry% *}
  tip=${entry##* }
  heads=$(gh pr list --repo "$repo" --state open --head "$branch" --json number --jq '.[].number')
  bases=$(gh pr list --repo "$repo" --state open --base "$branch" --json number --jq '.[].number')
  if [ -n "$heads$bases" ]; then
    echo "kept $branch: an open PR uses it now" >&2
    status=1
    continue
  fi
  back=0
  came_back "$branch" "$tip" || back=$?
  case $back in
    0)
      echo "kept $branch: it came back after GitHub deleted it" >&2
      status=1
      continue
      ;;
    1) ;;
    *)
      echo "cleanup-branches: cannot read the PR events of $branch, so it deletes no more branches. Run it again" >&2
      exit 1
      ;;
  esac
  live=$(live_default)
  if [ "$live" != "refs/heads/$default $main" ]; then
    echo "cleanup-branches: $default on $remote moved during the run, or $remote has a new default branch, so it deletes no more branches. Run it again" >&2
    exit 1
  fi
  if ! git push -q --force-with-lease="refs/heads/$branch:$tip" "$remote" ":refs/heads/$branch"; then
    echo "kept $branch: the delete push failed (the branch moved from $tip on $remote, or git or a hook failed), so it deletes no more branches. Fix the error and run it again" >&2
    exit 1
  fi
  echo "deleted $branch"
done
git fetch -q --prune "$remote"
exit $status
