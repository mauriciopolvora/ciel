#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
[[ -x node_modules/.bin/knip && -d site/node_modules ]] ||
    { echo "check-lint-types: node_modules is missing. Run bun install here and in site/." >&2; exit 1; }
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-types.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0

git ls-files -z -- 'tsconfig*.json' '*.[cm][jt]s' '*.[jt]s' '*.[jt]sx' '*package.json' scripts/lint/type-baseline.txt >"$scratch/listed"
tar -cf "$scratch/repo.tar" --null -T "$scratch/listed"

expect() {
    local want="$1" name="$2" text="$3" root="$scratch/repo" output status=0
    rm -rf "$root" && mkdir "$root" && tar -xf "$scratch/repo.tar" -C "$root"
    ln -s "$PWD/node_modules" "$root/node_modules"
    ln -s "$PWD/site/node_modules" "$root/site/node_modules"
    git -C "$root" init -q && git -C "$root" add -A
    git -C "$root" -c user.name=check -c user.email=check@example.com commit -qm base
    git -C "$root" update-ref refs/remotes/origin/main HEAD
    (cd "$root" && eval "$4") ||
        { printf 'check-lint-types: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    output="$(cd "$root" && env -u CI ${5:-} node scripts/lint/check-types.mjs 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

error='export const typed = "text".toFixed();'
site="$(awk '$2 == "site/public/assets/site.js" { print $1 }' scripts/lint/type-baseline.txt)"
expect 0 "the current code" "" ":"
expect 0 "the current code on GitHub Actions" "" ":" "CI=true GITHUB_ACTIONS=true"
bunfig=scripts/lint/check-bunfig.mjs
end="$(($(wc -l <"$bunfig") + 1))"
expect 1 "a @ts-nocheck directive" "$bunfig:$end has @ts-nocheck" "printf '// @ts-nocheck\\n' >>$bunfig"
expect 1 "a @ts-ignore directive" "$bunfig:$end has @ts-ignore" "printf '// @ts-ignore\\n' >>$bunfig"
expect 1 "a @ts-expect-error directive" "$bunfig:$end has @ts-expect-error" "printf '// @ts-expect-error\\n' >>$bunfig"
expect 1 "a JSDoc cast" "$bunfig:$end has /** @type {number} */" "printf 'export const wide = /** @type {number} */ (JSON.parse(\"1\"));\\n' >>$bunfig"
expect 1 "a JSDoc cast after a warning" "$bunfig:$end has /** WARNING: @type" \
    "printf 'export const warned = /** WARNING: @type {number} */ (JSON.parse(\"1\"));\\n' >>$bunfig"
expect 1 "a JSDoc cast over two lines" "$bunfig:$end has /** WARNING: @type" \
    "printf 'export const split = /** WARNING: @type\\n{number} */ (JSON.parse(\"1\"));\\n' >>$bunfig"
expect 0 "type tags in strings and a JSDoc declaration" "" \
    "printf '/** @type {string} */\\nexport const text = \"@ts-ignore @type {\";\\n' >>$bunfig"
expect 1 "a new type error" "check-docs.mjs has 1 type errors, and scripts/lint/type-baseline.txt allows 0" \
    "printf '%s\n' '$error' >>scripts/lint/check-docs.mjs"
expect 1 "a type error in the browser project" "site.js has $((${site:-0} + 1)) type errors" \
    "printf '%s\n' 'const late = 1; late.unref();' >>site/public/assets/site.js"
expect 1 "a type error in the JXA project" "ax-tree.js has 1 type errors" \
    "printf '%s\n' 'Application(\"Finder\");' >>.agents/skills/verify-ciel/scripts/ax-tree.js"
expect 1 "an implicit any in TypeScript" "wrangler.config.ts has 1 type errors" \
    "printf '%s\n' 'export const width = (value) => value;' >>site/wrangler.config.ts"
expect 1 "a count above the errors" "Lower its count to 0" \
    "printf '1 scripts/lint/check-docs.mjs\n' >>scripts/lint/type-baseline.txt"
expect 1 "a count raised over main" "The baseline only shrinks" \
    "printf '%s\n' '$error' >>scripts/lint/check-docs.mjs && printf '1 scripts/lint/check-docs.mjs\n' >>scripts/lint/type-baseline.txt"
expect 1 "a line at 0" "expected <count> <path>" "printf '0 scripts/lint/check-docs.mjs\n' >>scripts/lint/type-baseline.txt"
expect 1 "a path listed twice" "is listed again" "printf '1 scripts/lint/check-docs.mjs\\n1 scripts/lint/check-docs.mjs\\n' >>scripts/lint/type-baseline.txt"
expect 1 "a file in no project" "in no project" "printf 'export {};\n' >scripts/new.mjs && git add scripts/new.mjs"
expect 1 "a file dropped from its project" "in no project" \
    "sed -i.bak 's#\\.agents/skills/verify-ciel/scripts/\\*\\.js#.agents/skills/verify-ciel/scripts/window-frame.js#' tsconfig.jxa.json"
expect 1 "a type error in a repo declaration" "lenis.d.ts has 1 type errors" \
    "printf '%s\\n' 'type Missing = Absent;' >>scripts/lint/types/lenis.d.ts"
expect 1 "a compiler that writes to stderr" "output on stderr" \
    "mkdir bin && printf '#!/bin/sh\necho broken >&2\n' >bin/bun && chmod +x bin/bun" "PATH=$scratch/repo/bin:$PATH"
expect 1 "CI with no main" "cannot find the merge base" "git update-ref -d refs/remotes/origin/main" CI=1

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-types: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-lint-types: all cases pass"
