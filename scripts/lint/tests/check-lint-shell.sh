#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
unset $(git rev-parse --local-env-vars)
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

passing=(
    'bash scripts/lint/check-syntax.sh scripts/*.sh .githooks/pre-push'
    '    # bash -n a b in a comment line'
    'bash -x a b'
    'bash a.sh'
    'sh -c "echo hi"'
    'ssh -n host true'
    'find . -name "*.sh" -print'
    'echo tool.sh -n'
    'bash scripts/test.sh --name x'
    'set -o pipefail'
)
failing=(
    'bash -n "$script"'
    'bash -n a b'
    'bash -n scripts/*.sh'
    'bash -n "$@"'
    'bash -n "$f" >/dev/null invalid.sh'
    'bash -n "$f" 01-invalid.sh'
    'bash 2>/dev/null -n a.sh b.sh'
    'bash -O extglob -n a.sh b.sh'
    'bash -o errexit -n a.sh b.sh'
    'bash --noprofile -n a.sh b.sh'
    '/bin/bash -n a b'
    '"/bin/bash" "-n" a.sh b.sh'
    'sh -n a b'
    'bash -en a b'
    'bash -e -n a b'
    'bash -n &>/dev/null a.sh b.sh'
    'LC_ALL="C" bash -n a.sh b.sh'
    'echo ok; bash -n a b'
    'out="$(bash -n a.sh b.sh)"'
    'for f in *.sh; do bash -n "$f"; done'
    'bash -o noexec a.sh b.sh'
    'sh -o noexec a b'
    '"$BASH" -n a.sh b.sh'
    '${BASH} -n a b'
)
passing_yml='jobs:\n  a:\n    steps:\n      - run: bash scripts/lint/check-syntax.sh scripts/*.sh\n'
failing_yml=(
    'jobs:\n  a:\n    steps:\n      - run: bash -n a b\n'
    'jobs:\n  a:\n    steps:\n      - run: "bash \\"-n\\" a.sh b.sh"\n'
    "jobs:\n  a:\n    steps:\n      - run: 'bash -n \"\$f\"'\n"
    'jobs:\n  a:\n    steps:\n      - run: | # check\n          bash -n scripts/*.sh\n'
)
passing_git=(
    'unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE\ngit init -q x\n'
    'unset $(git rev-parse --local-env-vars)\ngit -C "$r" init -q\n'
    '# git init -q x\n'
    'echo "self.init(digit init)"\n'
    'unset GIT_DIR\ncat <<EOF\nexample\nEOF\ngit init -q x\n'
    'unset GIT_DIR\nf() {\n    git init -q "$1"\n}\n'
)
failing_git=(
    'git init -q x\n'
    'git -C "$r" init -q\n'
    "git -C 'two words' init -q\n"
    'scratch_git init -q\n'
    '(cd x && git init -q && git add -A)\n'
    'git -C "$r" init; git -C "$r" add -A\n'
    'out=$(git init -q x)\n'
    'git init -q x\nunset GIT_DIR\n'
    'unset GIT_DIRS\ngit init -q x\n'
    '# unset GIT_DIR\ngit init -q x\n'
    'cat <<\x27EXAMPLE\x27\nunset GIT_DIR\nEXAMPLE\ngit init -q x\n'
    'printf "%%s\\n" "use <<EOF"\nunset GIT_DIR\ngit init -q x\n'
    'printf "%%s\\n" "example; git init -q first"\n'
    ':; git init -q x\n'
    '"git" init -q x\n'
    'git</dev/null init -q x\n'
    '    unset GIT_DIR\ngit init -q x\n'
    '(cd x\nunset GIT_DIR\n)\ngit init -q x\n'
    'f() {\nunset GIT_DIR\n}\ngit init -q x\n'
)

failed=0
expect() {
    local want="$1" got=0 output
    shift
    output="$("$@" 2>&1)" || got=$?
    if [[ "$got" != "$want" ]]; then
        echo "$* exited $got, expected $want" >&2
        [[ -n "$output" ]] && echo "$output" >&2
        failed=1
    fi
}

printf '%s\n' "${passing[@]}" > "$scratch/pass.sh"
expect 0 bash scripts/lint/lint-shell.sh "$scratch/pass.sh"
printf "$passing_yml" > "$scratch/pass.yml"
expect 0 bash scripts/lint/lint-shell.sh "$scratch/pass.yml"
for index in "${!failing[@]}"; do
    printf '%s\n' "${failing[$index]}" > "$scratch/fail$index.sh"
    expect 1 bash scripts/lint/lint-shell.sh "$scratch/fail$index.sh"
done
for index in "${!failing_yml[@]}"; do
    printf "${failing_yml[$index]}" > "$scratch/fail$index.yml"
    expect 1 bash scripts/lint/lint-shell.sh "$scratch/fail$index.yml"
done
for index in "${!passing_git[@]}"; do
    printf "${passing_git[$index]}" > "$scratch/pass-git$index.sh"
    expect 0 bash scripts/lint/lint-shell.sh "$scratch/pass-git$index.sh"
done
for index in "${!failing_git[@]}"; do
    printf "${failing_git[$index]}" > "$scratch/fail-git$index.sh"
    expect 1 bash scripts/lint/lint-shell.sh "$scratch/fail-git$index.sh"
done
expect 1 bash scripts/lint/lint-shell.sh "$scratch/pass-git0.sh" "$scratch/fail-git0.sh"
expect 2 bash scripts/lint/lint-shell.sh "$scratch/missing.sh"
expect 0 bash scripts/lint/lint-shell.sh scripts/lint/check-syntax.sh

repo="$scratch/repo"
mkdir -p "$repo/scripts/lint" "$repo/site" "$repo/.github/workflows" "$repo/.githooks"
cp scripts/lint/lint-shell.sh scripts/lint/check-syntax.sh "$repo/scripts/lint/"
printf 'echo ok\n' > "$repo/site/ação.sh"
printf 'echo ok\n' > "$repo/site/a\"b.sh"
git -C "$repo" init -q
git -C "$repo" add -f -A
expect 0 bash "$repo/scripts/lint/lint-shell.sh"
for tracked in site/tool.sh .github/workflows/test.yaml .githooks/pre-commit .agents/skills/x/scripts/run.sh; do
    mkdir -p "$repo/$(dirname "$tracked")"
    printf 'bash -n a.sh b.sh\n' > "$repo/$tracked"
    git -C "$repo" add -f "$tracked"
    expect 1 bash "$repo/scripts/lint/lint-shell.sh"
    git -C "$repo" rm -qf "$tracked"
done
printf 'bash -n a.sh b.sh\n' > "$scratch/input=bad.sh"
expect 1 bash -c 'cd "$1" && bash "$2" input=bad.sh </dev/null' _ "$scratch" "$PWD/scripts/lint/lint-shell.sh"

printf 'echo ok\n' > "$scratch/good.sh"
printf 'if then\n' > "$scratch/bad.sh"
expect 0 bash scripts/lint/check-syntax.sh "$scratch/good.sh" "$scratch/good.sh"
expect 2 bash scripts/lint/check-syntax.sh "$scratch/good.sh" "$scratch/bad.sh"
expect 2 bash scripts/lint/check-syntax.sh
printf 'if then\n' > "$scratch/-s"
expect 2 bash -c 'cd "$1" && bash "$2" -s </dev/null' _ "$scratch" "$PWD/scripts/lint/check-syntax.sh"
exit "$failed"
