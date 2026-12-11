# Ciel

Ciel is a native macOS launcher for apps, files, window commands and speech to text, in Swift 6 and AppKit. People install it from the GitHub releases, and the site in `site/` links to them.

A rule that a machine can check goes in a lint, a test or a CI check, not here. Each check names its fix when it fails.

## Checks

- `bash scripts/check-fast.sh` runs the checks that need no macOS and that the diff against origin/main needs. `--full` runs all of them. `bun run test:changed` runs only the tests of the diff. Agent hosts run Linux, so the Swift build, the tests and the app journeys run only in CI (`bash scripts/check.sh` on macOS).
- Never use `--no-verify`. Never rerun a failed CI job to get it green: reproduce the failure, then fix it. A host fault (full disk, quota, missing tool or login) is not a flaky test: report the command and its error to the host owner. Verify posts PASS, FAIL or BLOCKED (the host stopped the run).
- Releases and site deploys run by hand: [docs/releasing.md](docs/releasing.md).

## Judgment rules

Nothing checks these: read them first.

- **Minimal UI.** Add no text, counts, hints, tabs or controls unless the operator asks. Past failure: filter tabs and a branding footer, each rejected with "minimal clean style".
- **Window access after a rebuild.** An ad-hoc rebuild or install gets a new code identity. macOS still shows Ciel as enabled, but `AXIsProcessTrusted()` returns false and window commands fail. After any rebuild or install, run a window command on the installed app before you report done. If access is gone, tell the operator to re-grant it (README, Window commands). Never run `tccutil`.
- **Read each new version in a `bun.lock` change.** The 7 day `minimumReleaseAge` does not hold back a version that the lockfile already has.

## PRs and reviews

- A fix PR for a bug that a PR with a Verify PASS shipped has the line `Verify missed: #<pr>` on its own line in its body, where `<pr>` is the PR that Verify passed. Rule from Maurício, 2026-12-05: "Yes, start both counting rules", so the gardener can count for the 2026-12-16 decision.
- The brief of each review child (each review round, the `risky pr reviewer` and the `tie-break`) tells it to end its last message with the line `Findings with evidence: <n>.`, where <n> is the number of its findings with runnable evidence, 0 when there are none.

## When the operator corrects you

Fix the mistake and encode it as a type, test, lint or mutant in the same change. A judgment rule that the operator has to repeat gets a check, and leaves this file.
