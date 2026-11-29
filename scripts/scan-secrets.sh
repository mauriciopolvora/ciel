#!/usr/bin/env bash
set -euo pipefail
set -f
# WARNING: a push sends the real commits, not the replace refs or the commits of a .git/info/grafts file, so the scan reads the history without them too. git prints a hint for each grafts file that it can open, and gitleaks reads that hint as an error, so the path is one that cannot exist.
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/dev/null/grafts

if [ $# -eq 0 ]; then
  echo "scan-secrets: give the commits to scan as git rev-list arguments, for example main..HEAD." >&2
  exit 1
fi
# WARNING: gitleaks gets the arguments as one string in --log-opts and splits it on spaces, and git rev-list reads --stdin, a path or an option that gitleaks does not see, so the two can read different commits. So each argument is --not, a commit or a range of two commits.
for arg; do
  [ "$arg" = --not ] && continue
  rev=${arg#^}
  case $rev in
    *...*) parts=("${rev%%...*}" "${rev#*...}") ;;
    *..*) parts=("${rev%%..*}" "${rev#*..}") ;;
    *) parts=("$rev") ;;
  esac
  for part in "${parts[@]}"; do
    if [[ -z $part || $part = -* || $part =~ [[:space:]] ]] || ! git rev-parse -q --verify "$part^{commit}" >/dev/null; then
      echo "scan-secrets: $arg is not a commit or a range of commits. Give commits, ranges (a..b) and --not only." >&2
      exit 1
    fi
  done
done
# WARNING: gitleaks exits 0 on a range git cannot read, so check the range first.
git rev-list "$@" >/dev/null
# WARNING: gitleaks reads the output of git log, and a git config can change it (color.ui, log.showRoot, log.abbrevCommit, diff.noprefix, a textconv), so the options fix the format. When its git log fails or writes to stderr (a missing diff.orderFile, or GIT_TRACE), gitleaks logs an error, stops the scan and exits 0, so a scan with an error line or a partial scan fails. --platform=none stops an error on a remote URL that gitleaks cannot read for links. -m scans the changes in merge commits. --text shows the changes of a file that a .gitattributes in the repo marks as binary or -diff.
opts="--text --no-color --no-ext-diff --no-textconv --root --format=medium --no-abbrev-commit --no-decorate --no-show-signature --date=default --src-prefix=a/ --dst-prefix=b/ -m"
# WARNING: log.diffMerges can hide the changes of a merge, and core.attributesFile or core.bigFileThreshold can mark a text file as binary, which gitleaks skips, so these settings get the git defaults. git -c writes GIT_CONFIG_PARAMETERS, every git version reads it, and its last entry wins over all other config, so the defaults go at its end and the settings of the user stay.
defaults="'log.diffMerges=separate' 'core.attributesFile=/dev/null' 'core.bigFileThreshold=512m'"
# WARNING: when its git log exits non-zero with no text on stderr, gitleaks logs only the debug line "command aborted", so the scan runs at the debug level, and the log keeps only that debug line.
scan=$(GIT_CONFIG_PARAMETERS="${GIT_CONFIG_PARAMETERS:+$GIT_CONFIG_PARAMETERS }$defaults" gitleaks git --no-banner --redact --platform=none --log-level debug --log-opts="$* $opts" . 2>&1) && status=0 || status=$?
plain=$(sed "s/"$'\e'"\[[0-9;]*m//g" <<<"$scan")
shown=$(awk '!/^[^ ]* DBG / || /^[^ ]* DBG command aborted/' <<<"$plain")
echo "$shown" >&2
[ "$status" -eq 0 ] || exit 1
if grep -Eq '^[^ ]* (ERR|FTL) |^[^ ]* DBG command aborted|^[^ ]* [A-Z]{3} .*partial scan' <<<"$shown" || ! grep -Eq '^[^ ]* INF no leaks found$' <<<"$shown"; then
  echo "scan-secrets: gitleaks did not scan all of the commits. Fix the git error above, then run it again." >&2
  exit 1
fi
