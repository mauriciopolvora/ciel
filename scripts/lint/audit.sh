#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scanner="${OSV_SCANNER:-osv-scanner}"
mkdir -p .build
report="$(mktemp "$PWD/.build/audit.XXXXXX")"
trap 'rm -f "$report"' EXIT

status=0
"$scanner" scan source --format json \
    -L Package.resolved \
    -L scripts/lint/wrappers/Package.resolved \
    -L bun.lock \
    -L site/bun.lock \
    -L requirements.txt:scripts/release/dmg-requirements.txt >"$report" || status=$?
if [[ $status -ne 0 && $status -ne 1 ]]; then
    printf 'audit.sh: osv-scanner exited %d, so the audit did not run. Put osv-scanner on the PATH or set OSV_SCANNER to it, and check that each lockfile that audit.sh names still exists.\n' "$status" >&2
    exit 2
fi
if ! jq -e '.results | type == "array"' "$report" >/dev/null 2>&1; then
    printf 'audit.sh: osv-scanner wrote no JSON report with a results list, so the audit did not run. Run the osv-scanner command in audit.sh by hand to read its error.\n' >&2
    exit 2
fi

high="$(jq -r '
  [.results[]?.packages[]? | . as $p | .groups[]?
    | . as $g
    | select(
        any($g.ids[]; startswith("MAL-"))
        or ((.max_severity // "") | tonumber? // 0) >= 7
        or any($p.vulnerabilities[]? | select(.id as $id | $g.ids | index($id));
          (.database_specific.severity // "" | ascii_upcase) | . == "HIGH" or . == "CRITICAL"))
    | "\($p.package.ecosystem) \($p.package.name) \($p.package.version): \($g.ids | join(", ")) (CVSS \($g.max_severity // "unknown"))"]
  | unique[]' "$report")"
if [[ -n "$high" ]]; then
    printf 'audit.sh: malware, high or critical advisories:\n%s\nUpdate each package to a version that fixes its advisory: swift package update <name> in the folder of Package.resolved or scripts/lint/wrappers/Package.resolved, bun update <name> in the folder of bun.lock or site/bun.lock, and a new pin in scripts/release/dmg-requirements.txt.\n' "$high" >&2
    exit 1
fi
printf 'audit: no malware, high or critical advisory\n'
