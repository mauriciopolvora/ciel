#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/check-lint-workflows.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
case_number=0

expect() {
    local want="$1" name="$2" script="$3" text="$4" root output status=0
    case_number=$((case_number + 1))
    root="$scratch/$case_number"
    mkdir -p "$root/scripts/lint"
    cp scripts/lint/check-workflows.mjs scripts/lint/check-dependabot.mjs scripts/lint/check-pass-reuse.mjs scripts/lint/gate-forms.mjs scripts/lint/yaml.mjs "$root/scripts/lint/"
    cp -R .github "$root/.github"
    ln -s "$PWD/node_modules" "$root/node_modules"
    (cd "$root" && eval "$5") ||
        { printf 'check-lint-workflows: %s: the command that breaks the copy failed.\n' "$name" >&2; exit 1; }
    git -C "$root" init -q
    git -C "$root" add .github
    output="$(node "$root/scripts/lint/$script" 2>&1)" || status=$?
    if [[ "$status" -ne "$want" || "$output" != *"$text"* ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$output"
        failures=$((failures + 1))
    fi
}

checks=.github/workflows/checks.yml
expect 0 "the current workflows" check-workflows.mjs "" ":"
expect 1 "a gate that misses a job" check-workflows.mjs "job gate does not need check" \
    "sed -i.bak 's/needs: \\[check, app, check-fast,/needs: [app, check-fast,/' $checks && rm $checks.bak && grep -q 'needs: \\[app, check-fast,' $checks"
expect 1 "no gate job" check-workflows.mjs "no job writes the check gate" \
    "sed -i.bak 's/^  gate:/  summary:/' $checks && rm $checks.bak"
expect 1 "a step on sh" check-workflows.mjs "has the shell sh" \
    "printf 'on: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - shell: sh\n        run: echo hi\n' >.github/workflows/sh.yml"
expect 1 "a close and another event in one workflow" check-workflows.mjs "runs on a pull_request close and on other events" \
    "printf 'on:\n  pull_request:\n    types: [opened, closed]\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - shell: bash\n        run: echo hi\n' >.github/workflows/close.yml"
expect 0 "the current pass reuse" check-pass-reuse.mjs "" ":"
expect 1 "a lookup on a fork pull request" check-pass-reuse.mjs "the lookup mutants_1 has the condition" \
    "perl -0pi -e 's/(        if: )[^\n]*\n(        id: mutants_1)/\$1github.event_name != \x27push\x27\n\$2/' $checks && grep -q \"if: github.event_name != 'push'\" $checks"
expect 1 "a job that goes on after a failure" check-pass-reuse.mjs "job coverage-dead-code has continue-on-error" \
    "perl -0pi -e 's/(  coverage-dead-code:\n)/\$1    continue-on-error: true\n/' $checks && grep -q '^    continue-on-error: true' $checks"
expect 1 "a record of another hash" check-pass-reuse.mjs "has no step with the id record" \
    "perl -0pi -e 's/(JOB: mutants-2\n(?:.*\n)*?          echo \"hash=)\\\$hash/\$1HEAD/' $checks && grep -q 'echo \"hash=HEAD' $checks"
expect 1 "a job that keeps the files outside its key" check-pass-reuse.mjs "does not run bash scripts/job-inputs.sh --prune coverage-dead-code" \
    "perl -0pi -e 's/--prune coverage-dead-code/coverage-dead-code/' $checks && ! grep -q -e '--prune coverage-dead-code' $checks"
expect 1 "no stop on a closed pull request" check-pass-reuse.mjs "fails on a closed pull request" \
    "perl -0pi -e 's/state != .open./state == \x27draft\x27/' $checks && grep -q \"state == 'draft'\" $checks"
expect 1 "a closed pull request step that only prints exit 1" check-pass-reuse.mjs "fails on a closed pull request" \
    "perl -0pi -e 's/\n          exit 1\n/\n          echo exit 1\n/' $checks && grep -q '          echo exit 1' $checks"
expect 1 "a step that goes on after a failure" check-pass-reuse.mjs "has continue-on-error" \
    "perl -0pi -e 's/(          SHARD: 1\/2\n)/\$1        continue-on-error: true\n/' $checks && grep -q 'continue-on-error: true' $checks"
expect 1 "a macOS step that runs on a reused pass" check-pass-reuse.mjs "so a reused pass runs no step on Linux" \
    "perl -0pi -e 's/(      - name: Check that the tests catch each recorded past mistake\n        if: )[^\n]*/\$1\\\$\\{\\{ !cancelled() \\}\\}/' $checks && grep -q 'if: \\\${{ !cancelled() }}' $checks"
expect 1 "a step after the save" check-pass-reuse.mjs "does not end with an actions/cache/save step" \
    "perl -0pi -e 's/(          key: ciel-passed-coverage-dead-code-... steps.record[^\n]*\n)/\$1      - if: needs.passed.outputs.coverage_dead_code != \x27true\x27\n        run: echo late\n/' $checks && grep -q 'run: echo late' $checks"
expect 1 "a lookup of the inputs of another job" check-pass-reuse.mjs "has no step with the id inputs" \
    "perl -0pi -e 's/job-inputs.sh \"\\\$job\"/job-inputs.sh coverage/' $checks && grep -q 'job-inputs.sh coverage)' $checks"
expect 1 "a macOS job with no lookup" check-pass-reuse.mjs "runs on macOS but has no output in the passed job" \
    "perl -0pi -e 's/      coverage_dead_code: [^\n]*\n//' $checks"
expect 1 "an edit of the base that reuses a result" check-pass-reuse.mjs "an edit of the base or of a fork pull request could reuse" \
    "perl -0pi -e 's/ && github.event.changes.base == null//' $checks && ! grep -q 'changes.base == null' $checks"
expect 1 "an edit that skips a job it does not judge" check-pass-reuse.mjs "so an edit could skip a macOS job that it does not judge" \
    "perl -0pi -e 's/ mutants-2 coverage-dead-code\n/ mutants-2\n/' $checks && grep -q 'app mutants-1 mutants-2\$' $checks"
expect 1 "an edit step that cannot read the runs" check-pass-reuse.mjs "does not have the permission actions: read" \
    "perl -0pi -e 's/      actions: read\n//' $checks && ! grep -q 'actions: read' $checks"
expect 1 "an output that ignores the edit reuse" check-pass-reuse.mjs "passed output coverage_dead_code is" \
    "perl -0pi -e 's/(      coverage_dead_code: ).*\n/\$1\\\$\\{\\{ steps.coverage_dead_code.outputs.cache-hit \\}\\}\n/' $checks && grep -q '^      coverage_dead_code: \\\${{ steps.coverage_dead_code' $checks"
expect 1 "a merged pull request on another event" check-pass-reuse.mjs "another event could reuse the results of a merged pull request" \
    "perl -0pi -e 's/if: [^\n]*(\n        id: merged)/if: github.event_name != \x27pull_request\x27\$1/' $checks && grep -B1 'id: merged' $checks | grep -q '!='"
expect 1 "a merged step that skips a job it does not judge" check-pass-reuse.mjs "could skip a macOS job that it does not judge, or fail on an API error" \
    "perl -0pi -e 's/ coverage-dead-code( \|\| echo)/\$1/' $checks && grep -q 'mutants-2 || echo' $checks"
expect 1 "a merged step that can fail the run" check-pass-reuse.mjs "or fail on an API error" \
    "perl -0pi -e 's/( coverage-dead-code) \|\| echo[^\n]*/\$1/' $checks && ! grep -q 'The lookup failed' $checks"
expect 1 "a merged step on another repo" check-pass-reuse.mjs "with only GH_TOKEN set" \
    "perl -0pi -e 's/(        id: merged\n        env:\n)/\$1          GITHUB_REPOSITORY: other\/repo\n/' $checks && grep -q 'GITHUB_REPOSITORY: other' $checks"
expect 1 "a merged step that cannot read the pull request" check-pass-reuse.mjs "does not have the permission pull-requests: read" \
    "perl -0pi -e 's/      pull-requests: read\n//' $checks && ! grep -q 'pull-requests: read' $checks"
expect 1 "a checkout without the parent" check-pass-reuse.mjs "does not have fetch-depth: 2" \
    "perl -0pi -e 's/          fetch-depth: 2\n//' $checks && ! grep -q 'fetch-depth: 2' $checks"
expect 1 "an output that ignores the merged reuse" check-pass-reuse.mjs "passed output check is" \
    "perl -0pi -e 's/ \|\| steps.merged.outputs.reuse == .true.//' $checks && ! grep -q '^      check: .*merged' $checks"
saves="does not end with its merged step and then one actions/cache/save step for each output"
expect 1 "a pass that main does not save" check-pass-reuse.mjs "$saves" \
    "perl -0pi -e 's/      - name: Save the pass of coverage-dead-code for main\n(        .*\n)+//' $checks && ! grep -q 'Save the pass of coverage-dead-code' $checks"
expect 1 "a save without a reuse" check-pass-reuse.mjs "$saves" \
    "perl -0pi -e 's/steps.merged.outputs.reuse == .true. && (steps.coverage_dead_code)/\$1/' $checks && grep -q 'if: steps.coverage_dead_code.outputs' $checks"
expect 1 "a save of the record of another job" check-pass-reuse.mjs "$saves" \
    "perl -0pi -e 's/(for main\n(?:        .*\n)*?          path: .build\/passed\/)mutants-1/\$1mutants-2/' $checks && [ \$(grep -c 'path: .build/passed/mutants-2' $checks) = 4 ]"
expect 1 "a save with the key of another job" check-pass-reuse.mjs "$saves" \
    "perl -0pi -e 's/(cache.save.*\n.*\n.*\n          key: ciel-passed-check-... steps.inputs.outputs.)check/\$1coverage_dead_code/' $checks && grep -q 'passed-check-.*outputs.coverage' $checks"
expect 1 "another save before the merged step" check-pass-reuse.mjs "$saves" \
    "perl -0pi -e 's/(      - name: Hash the files)/      - uses: actions\/cache\/save\@v6.1.0\n\$1/' $checks && grep -A1 'uses: actions/cache/save' $checks | grep -q 'Hash the files'"
expect 1 "a step between the merged step and the saves" check-pass-reuse.mjs "$saves" \
    "perl -0pi -e 's/(      - name: Save the pass of check for main)/      - run: echo late\n\$1/' $checks && grep -q 'run: echo late' $checks"
expect 0 "the current dependabot file" check-dependabot.mjs "" ":"
expect 1 "no github-actions entry" check-dependabot.mjs "has no github-actions entry" \
    "sed -i.bak 's/package-ecosystem: github-actions/package-ecosystem: npm/' .github/dependabot.yml && rm .github/dependabot.yml.bak"
expect 1 "a short cooldown" check-dependabot.mjs "cooldown.default-days: 1" \
    "perl -0pi -e 's/default-days: 7/default-days: 1/' .github/dependabot.yml"
expect 1 "no dependabot file" check-dependabot.mjs "is missing" "rm .github/dependabot.yml"

if [[ "$failures" -gt 0 ]]; then
    printf 'check-lint-workflows: %s cases failed\n' "$failures" >&2
    exit 1
fi
echo "check-lint-workflows: ok ($case_number cases)"
