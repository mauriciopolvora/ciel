#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

skill=.agents/skills/verify-ciel
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-features.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0

expect() {
    local want="$1" name="$2" text="$3" root="$scratch/repo" output status=0
    rm -rf "$root" && mkdir -p "$root/.agents/skills"
    cp -R "$skill" "$root/$skill"
    (cd "$root/$skill" && eval "$4") ||
        { printf 'check-lint-features: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    output="$(node "$root/$skill/scripts/check-features.mjs" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

expect 0 "the current feature files" "every entry point names its proof" ":"
expect 1 "an entry point with no proof" 'the entry point "- Click an app row." names no proof' \
    'sed -i.bak "s/^- Click an app row. Driven by \*\*Click\*\*\.$/- Click an app row./" features/open-app.md'
expect 1 "an entry point that names a step that is not there" "names the step **Tap**, but open-app.md has no step" \
    'sed -i.bak "s/Driven by \*\*Click\*\*\./Driven by **Tap**./" features/open-app.md'
expect 1 "a step that another file names, renamed" "names the step **Sections**, but settings.md has no step" \
    'sed -i.bak "s/^- \*\*Sections\.\*\*/- **Tabs.**/" features/settings.md'
expect 1 "an entry point that is driven and not covered" "says both Driven by and Not covered" \
    'sed -i.bak "s/^- Click an app row. Driven by \*\*Click\*\*\.$/- Click an app row. Not covered: no mouse. Driven by **Click**./" features/open-app.md'
expect 1 "a Driving section with no Preconditions" "does not start with Preconditions:" \
    'sed -i.bak "/^Preconditions:$/d" features/site.md'
expect 1 "the H2s in another order" "A feature file has exactly Sub-features" \
    'sed -i.bak "s/^## Gotchas$/## Notes/" features/onboarding.md'
expect 1 "a second paragraph before the first H2" "does not start with an H1 and one paragraph" \
    'sed -i.bak "1a\\
\\
A second paragraph." features/onboarding.md'
expect 1 "a journey with no feature file" "journey typography has no features/typography.md" 'rm features/typography.md'
expect 1 "a feature file with no journey" "dictation.md: has no journey" 'cp features/onboarding.md features/dictation.md && printf -- "- [Dictation](./dictation.md): x\n" >>features/README.md'
expect 1 "a feature file not in the index" "is not listed under Features" 'sed -i.bak "/(\.\/whats-new\.md)/d" features/README.md'
expect 1 "a journey that journey all skips" "journey all runs" 'sed -i.bak "s/for name in launcher-search open-app /for name in launcher-search /" scripts/ciel-verify.sh'

[[ "$failures" -eq 0 ]] || exit 1
echo "check-lint-features: every case gave the expected result."
