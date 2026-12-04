# Ciel

Ciel is a native macOS launcher for apps, files, window commands and speech to text, in Swift 6 and AppKit. People install it from the GitHub releases, and the site in `site/` links to them.

A rule that a machine can check goes in a lint, a test or a CI check, not here. Each check names its fix when it fails.

## Checks

- `bash scripts/check-fast.sh` runs every check that needs no macOS. Agent hosts run Linux, so the Swift build, the tests and the app journeys run only in CI (`bash scripts/check.sh` on macOS).
- Never use `--no-verify`. Never rerun a failed CI job to get it green: reproduce the failure, then fix it.
- Releases and site deploys run by hand: `docs/releasing.md`.

## Judgment rules

Nothing checks these, so read them before you start.

- **Minimal black UI.** No chrome, no color beyond the gray tokens, and no added text, counts, hints, tabs or controls unless the operator asks. For UI work, read `docs/design-system.md`. Past failure: filter tabs, a branding footer and "soft sky colors", each rejected with "minimal clean style" and "make it black".
- **Window access after a rebuild.** An ad-hoc rebuild or install gets a new code identity. macOS still shows Ciel as enabled, but `AXIsProcessTrusted()` returns false and window commands fail. After any rebuild or install, run a window command on the installed app before you report done. If access is gone, tell the operator to re-grant it (README, Window commands). Never run `tccutil`.
- **Read each new version in a `bun.lock` change.** The 7 day `minimumReleaseAge` does not hold back a version that the lockfile already has.

## When the operator corrects you

Fix the mistake and encode it as a type, test, lint or mutant in the same change. Add a judgment rule here only when no check can catch it. A judgment rule that the operator has to repeat gets a check, and leaves this file.
