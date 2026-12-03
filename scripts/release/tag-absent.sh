#!/bin/bash
set -uo pipefail
if [[ $# -ne 1 || ! "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Usage: tag-absent.sh v<x.y.z>\nExits 0 only when origin has no tag of that name, and fails when the tag exists or git cannot read the tags.\n' >&2
    exit 64
fi
status=0
git ls-remote --exit-code --tags origin "refs/tags/$1" >/dev/null || status=$?
case "$status" in
2) exit 0 ;;
0) printf 'Tag %s already exists. Pick a new version.\n' "$1" >&2 ;;
*) printf 'Could not read the tags of origin: git ls-remote exited with %s. Run the release again when GitHub answers.\n' "$status" >&2 ;;
esac
exit 1
