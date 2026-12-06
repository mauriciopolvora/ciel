#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-env.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0
# WARNING: the self-test builds each CIEL_ name from two parts, or check-env would read the names in this file as orphan variables.
model="CIEL""_MODEL"

expect() {
    local want="$1" name="$2" text="$3" root output status=0
    case_number=$((case_number + 1))
    root="$scratch/$case_number"
    mkdir -p "$root/scripts/lint" "$root/docs"
    cp scripts/lint/check-env.mjs "$root/scripts/lint/"
    sed -i 's/new Set(\[[^]]*\])/new Set([])/' "$root/scripts/lint/check-env.mjs"
    printf '#!/bin/bash\nmodel="${%s:-small}"\n' "$model" >"$root/scripts/run.sh"
    printf 'Set `%s` to run the large model.\n' "$model" >"$root/docs/run.md"
    git -C "$root" init -q
    (cd "$root" && eval "$4" && git add -A) ||
        { printf 'check-lint-env: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    output="$(node "$root/scripts/lint/check-env.mjs" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "a variable that a doc names" "" ":"
expect 1 "a deleted doc, as in #60" "scripts/run.sh:2 reads $model, but no other tracked file names it" 'rm docs/run.md'
expect 0 "a variable that a workflow sets" "" 'rm docs/run.md && mkdir -p .github/workflows && printf "env:\n  %s: large\n" "$model" >.github/workflows/ci.yml'
expect 1 "a variable that its own script sets before it runs itself again" "add it to setByTheirOwnFile" 'rm docs/run.md && printf "%s=large exec \"\$0\"\n" "$model" >>scripts/run.sh'
expect 0 "a variable that setByTheirOwnFile lists" "" 'rm docs/run.md && sed -i "s/new Set(\[\])/new Set([\"$model\"])/" scripts/lint/check-env.mjs'
expect 1 "a setByTheirOwnFile entry that no file names" "lists ${model}_GONE in setByTheirOwnFile" 'sed -i "s/new Set(\[\])/new Set([\"${model}_GONE\"])/" scripts/lint/check-env.mjs'
expect 1 "a doc that git does not track" "reads $model," 'rm docs/run.md && printf "/notes.md\n" >.gitignore && printf "%s\n" "$model" >notes.md'
expect 1 "a variable with a longer name in the doc" "reads $model," 'printf "Set %s_DIR.\n" "$model" >docs/run.md'
expect 1 "a Swift read" "Sources/Main.swift:1 reads ${model}_TRACE" 'mkdir Sources && printf "let a = Environment.value(\"%s_TRACE\")\n" "$model" >Sources/Main.swift'
expect 0 "a name of another project" "" 'printf "%s\n" "a=\${OTHER_MODEL:-small}" >>scripts/run.sh'
expect 1 "a set in a comment" "reads $model," 'rm docs/run.md && printf "# An old example used %s=large\n" "$model" >>scripts/run.sh'
expect 1 "a set in a quoted example" "reads $model," 'rm docs/run.md && printf "echo \"Example: %s=large\"\n" "$model" >>scripts/run.sh'
expect 1 "a workflow that sets the variable and reads it" "reads $model," 'rm docs/run.md scripts/run.sh && mkdir -p .github/workflows && printf "env:\n  %s: large\njobs:\n  a:\n    steps:\n      - run: echo \"\$%s\"\n" "$model" "$model" >.github/workflows/ci.yml'
expect 1 "a set in a commented Node line" "reads $model," 'rm docs/run.md && printf "// process.env.%s = \"large\";\n" "$model" >>scripts/run.sh'
expect 1 "a Git config that adds the column" "scripts/run.sh:2 reads $model," 'rm docs/run.md && git config grep.column true'
expect 1 "a file name that Git quotes" "scripts/café.sh:2 reads $model," 'rm docs/run.md && mv scripts/run.sh scripts/café.sh'
expect 1 "a file name with a newline" "$(printf 'scripts/a\nb.sh'):2 reads $model," 'rm docs/run.md && mv scripts/run.sh "$(printf "scripts/a\nb.sh")"'
expect 1 "a name with lowercase letters" "reads ${model}_Trace" 'printf "%s\n" "a=\${${model}_Trace:-x}" >>scripts/run.sh'

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-env: %s cases failed\n' "$failures" >&2
    exit 1
fi
