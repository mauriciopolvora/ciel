#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

# WARNING: a hook sets GIT_DIR and other git variables, which would point the scratch repo at the real one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-docs.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
dash="$(printf '\342\200\224')"
tick='`'
skill=.agents/skills/verify-ciel/SKILL.md
stale=', but git tracks no file or folder at that path'

git ls-files -z >"$scratch/listed"
tar -cf "$scratch/repo.tar" --null -T "$scratch/listed"

expect() {
    local want="$1" name="$2" text="$3" root="$scratch/repo" output status=0
    rm -rf "$root" && mkdir "$root" && tar -xf "$scratch/repo.tar" -C "$root"
    git -C "$root" init -q && git -C "$root" add -A
    (cd "$root" && eval "$4") ||
        { printf 'check-lint-docs: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    output="$(node "$root/scripts/lint/check-docs.mjs" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* || (-n "${5:-}" && "$output" == *"$5"*) ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s" and without "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "${5:-}" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "the current docs" "" ":"
expect 1 "an em dash in a doc" "README.md:$(($(wc -l <README.md) + 1)):a $dash b" 'printf "a %s b\n" "$dash" >>README.md'
expect 1 "an em dash in a script" "scripts/x.sh:1:echo $dash" 'mkdir -p scripts && printf "echo %s\n" "$dash" >scripts/x.sh && git add scripts/x.sh'
expect 0 "an em dash in a font licence that ships verbatim" "" 'printf "a %s b\n" "$dash" >>Resources/Fonts/LICENSE.txt && git add Resources/Fonts/LICENSE.txt'
expect 1 "an em dash in another text file next to the font licences" "Resources/Fonts/README.txt:1:a $dash b" 'printf "a %s b\n" "$dash" >Resources/Fonts/README.txt && git add Resources/Fonts/README.txt'
expect 1 "an em dash in a licence of a font folder that is not listed" "Resources/Fonts/serif/OFL.txt:1:a $dash b" 'mkdir -p Resources/Fonts/serif && printf "a %s b\n" "$dash" >Resources/Fonts/serif/OFL.txt && git add Resources/Fonts/serif/OFL.txt'
expect 1 "an em dash in a resource that is not a font" "Resources/x.txt:1:a $dash b" 'printf "a %s b\n" "$dash" >Resources/x.txt && git add Resources/x.txt'
expect 0 "an em dash in an untracked file" "" 'printf "a %s b\n" "$dash" >notes.txt'
expect 1 "a doc not on the list" "docs/new.md is not on the docs list" 'printf "# New\n" >docs/new.md && git add docs/new.md'
expect 1 "a doc over its cap" "docs/artwork.md has" 'for i in $(seq 20); do echo line; done >>docs/artwork.md'
expect 1 "a cap far over its doc" "README.md has 60 lines, $(($(sed -n 's/^  "README.md": \([0-9]*\),$/\1/p' scripts/lint/check-docs.mjs) - 60)) under its cap" 'head -n 60 README.md >short && mv short README.md'
expect 1 "a listed doc git does not track" "docs/artwork.md is on the docs list" 'rm docs/artwork.md'
expect 1 "AGENTS.md over its byte cap" "byte cap" 'head -c 4097 /dev/zero | tr "\0" a >>AGENTS.md'
expect 1 "README.md over 6144 bytes" "over the 6144 byte cap" 'head -c 6145 /dev/zero | tr "\0" a >>README.md'
expect 1 "a CLAUDE.md file" "CLAUDE.md must be a symlink" 'rm CLAUDE.md && cp AGENTS.md CLAUDE.md'
expect 1 "a CLAUDE.md link to another file" "CLAUDE.md must be a symlink" 'ln -sfn README.md CLAUDE.md'
expect 1 "no AGENTS.md" "AGENTS.md is missing" 'rm AGENTS.md'
expect 1 "a skill with no .claude link" ".claude/skills/verify-ciel must be a symlink" 'rm .claude/skills/verify-ciel'
expect 1 "a .claude link with no skill" "has no .agents/skills/ghost" 'ln -s ../../.agents/skills/ghost .claude/skills/ghost'
expect 1 "a stale path in a code span in AGENTS.md" "AGENTS.md:$(($(wc -l <AGENTS.md) + 1)) names scripts/check-doc.mjs$stale" 'printf "Run %sscripts/check-doc.mjs%s.\n" "$tick" "$tick" >>AGENTS.md'
expect 1 "a stale link in a skill" "$skill:$(($(wc -l <"$skill") + 1)) names features/gone.md$stale" 'printf "See [the recipe](features/gone.md).\n" >>"$skill"'
expect 1 "a stale path in a skill feature doc" ".agents/skills/verify-ciel/features/onboarding.md:$(($(wc -l <.agents/skills/verify-ciel/features/onboarding.md) + 1)) names Sources/Ciel/Gone.swift$stale" 'printf "Read %sSources/Ciel/Gone.swift%s.\n" "$tick" "$tick" >>.agents/skills/verify-ciel/features/onboarding.md'
expect 1 "a stale reference link in a skill" "$skill:$(($(wc -l <"$skill") + 1)) names docs/gone.txt$stale" 'printf "[setup]: docs/gone.txt\n" >>"$skill"'
expect 1 "a stale path through the skill link" "$skill:$(($(wc -l <"$skill") + 1)) names .claude/skills/verify-ciel/gone.md$stale" 'printf "Read %s.claude/skills/verify-ciel/gone.md%s.\n" "$tick" "$tick" >>"$skill"'
expect 1 "a stale path after a nested fence" "$skill:$(($(wc -l <"$skill") + 6)) names scripts/gone.sh$stale" 'printf "%smarkdown\n%s\nRun %sscripts/fenced.sh%s.\n%s\n%s\nRun %sscripts/gone.sh%s.\n" "$tick$tick$tick$tick" "$tick$tick$tick" "$tick" "$tick" "$tick$tick$tick" "$tick$tick$tick$tick" "$tick" "$tick" >>"$skill"' "scripts/fenced.sh"
expect 1 "a stale path after a CRLF fence" "$skill:$(($(wc -l <"$skill") + 4)) names scripts/gone.sh$stale" 'printf "~~~\r\nRun %sscripts/fenced.sh%s.\r\n~~~\r\nRun %sscripts/gone.sh%s.\n" "$tick" "$tick" "$tick" "$tick" >>"$skill"' "scripts/fenced.sh"
expect 1 "a stale link after a backtick that a longer run does not close" "$skill:$(($(wc -l <"$skill") + 1)) names gone.md$stale" 'printf "%s[a link](gone.md)%s\n" "$tick" "$tick$tick" >>"$skill"'
expect 1 "a stale explicit path in a folder git does not track" "$skill:$(($(wc -l <"$skill") + 1)) names ./retired-tools/verify.sh$stale" 'printf "Run %s./retired-tools/verify.sh%s.\n" "$tick" "$tick" >>"$skill"'
expect 1 "a stale path after one line of code in three backticks" "$skill:$(($(wc -l <"$skill") + 2)) names scripts/gone.sh$stale" 'printf "%sbash x%s\nRun %sscripts/gone.sh%s.\n" "$tick$tick$tick" "$tick$tick$tick" "$tick" "$tick" >>"$skill"'
expect 0 "a fence in a blockquote" "" 'printf "> %sbash\n> Run %sscripts/gone.sh%s.\n> %s\n" "$tick$tick$tick" "$tick" "$tick" "$tick$tick$tick" >>"$skill"'
expect 1 "a stale path after a line indented as code" "$skill:$(($(wc -l <"$skill") + 2)) names scripts/gone.sh$stale" 'printf "    %sbash\nRun %sscripts/gone.sh%s.\n" "$tick$tick$tick" "$tick" "$tick" >>"$skill"'
expect 1 "a stale path after a fence with an indented and a quoted backtick line" "$skill:$(($(wc -l <"$skill") + 6)) names scripts/gone.sh$stale" 'printf "%s\n    %s\n> %s\nRun %sscripts/fenced.sh%s.\n%s\nRun %sscripts/gone.sh%s.\n" "$tick$tick$tick" "$tick$tick$tick" "$tick$tick$tick" "$tick" "$tick" "$tick$tick$tick" "$tick" "$tick" >>"$skill"' "scripts/fenced.sh"
expect 1 "a stale path after a quote that ends in an open fence" "$skill:$(($(wc -l <"$skill") + 3)) names scripts/gone.sh$stale" 'printf "> %sbash\n> Run %sscripts/fenced.sh%s.\nRun %sscripts/gone.sh%s.\n" "$tick$tick$tick" "$tick" "$tick" "$tick" "$tick" >>"$skill"' "scripts/fenced.sh"
expect 0 "a fence in a nested quote" "" 'printf ">  > %sbash\n>  > Run %sscripts/gone.sh%s.\n>  > %s\n" "$tick$tick$tick" "$tick" "$tick" "$tick$tick$tick" >>"$skill"'
expect 0 "code spans and links in a skill that git tracks" "" 'printf "%s\n" "%s%sa %stick%s and [a link in code](gone.md)%s%s and %s[a link](gone.md)%s" "%s.claude/skills/verify-ciel/SKILL.md%s, [a link through the skill](../../../../.claude/skills/verify-ciel/SKILL.md) and %s./scripts/check-fast.sh%s" | sed "s/%s/$tick/g" >>.agents/skills/verify-ciel/features/README.md'
expect 0 "words in a skill that are not stale repo paths" "" 'printf "%s\n" "%shttps://example.com/scripts/gone.mjs%s, %sorigin/main%s, %s~/.config/gone.env%s, %sscripts/*.sh%s and %sSources/<name>.swift%s" "%sscripts/check-fast.sh%s, %s.build/out/gone.json%s (ignored), [the list](features/README.md) and [a page](https://example.com/gone.md)" "~~~" "node scripts/made-by-this-block.mjs > .github/gone.json" "~~~" | sed "s/%s/$tick/g" >>"$skill"'
expect 0 "a stale path in a doc that is not AGENTS.md or a skill" "" 'printf "Run %sscripts/check-doc.mjs%s.\n" "$tick" "$tick" >>CONTRIBUTING.md'

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-docs: %s cases failed\n' "$failures" >&2
    exit 1
fi
