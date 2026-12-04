# Ciel

Ciel is a native macOS launcher for apps, files, window commands and speech to text, in Swift 6 and AppKit. People install it from the GitHub releases, and the site in `site/` links to them.

This file stays under 4 KB (`scripts/lint/check-docs.mjs`), and `CLAUDE.md` is a symlink to it. A rule that a machine can check goes in a lint, a test or a CI check, not here.

## Layout

- `Sources/CielCore`: search, ranking, usage history, speech and window geometry, with no AppKit. `Sources/Ciel`: the app, by feature. `Sources/CielMain`: the entry point. `Sources/CielBenchmarks`: the search benchmark.
- `Tests`: Swift Testing suites. `scripts`: build, release and checks. `site`: the website, a Cloudflare Worker, and `e2e` its Playwright specs. `docs`: design, artwork and release notes.

## Checks

- `git config core.hooksPath .githooks` turns on the hooks once per clone. Never use `--no-verify`.
- `bash scripts/check-fast.sh` runs every check that needs no macOS. Agent hosts run Linux, so the Swift build, tests, format, native checks and `scripts/mutants.sh` run only in CI (`bash scripts/check.sh` on macOS).
- Format Swift with the `swift format` command in `CONTRIBUTING.md`. Run tests with `bash scripts/test.sh`, not bare `swift test`.
- Never rerun a failed CI job to get it green. Reproduce the failure, then fix it.
- Each check names its fix when it fails. Before you change an area, find its checks: saved data and shortcuts (`SavedDataTests`, `HotKeysTests`), windows (`WindowOperationTests`, `FrameSettleTests`), launcher, file and meaning search (`Launcher*`, `File*` and `Meaning*` tests, `scripts/benchmark.sh`), What's New and updates (`WhatsNewTests`, `UpdaterTests`), design (`ContrastTests`, `TypographyTests`, `MotionTests`, `FilesPaneTests`), the native modes of `check.sh`, past mistakes (`scripts/mutants.sh`), release (`scripts/release/check-*.sh`), and source and repo rules (the `scripts/lint` checks in `check-fast.sh`).

## Verify

Read `.agents/skills/verify-ciel/SKILL.md` before you prove a change in the app or the site. `bash .agents/skills/verify-ciel/scripts/ciel-verify.sh journey all` drives a copy of `dist/Ciel.app` the way a user does, and CI runs it after the build.

## Deploy

- Releases ship by hand through `.github/workflows/release.yml` from main, after a passed `Check Ciel` push run on that commit. `docs/releasing.md` has the steps.
- The site deploys by hand: `bun run deploy` in `site/`.

## Judgment rules

Nothing checks these, so read them before you start.

- **Minimal black UI.** No chrome, no color beyond the gray tokens, and no added text, counts, hints, tabs or controls unless the operator asks. For UI work, read `docs/design-system.md`. Past failure: filter tabs, a branding footer and "soft sky colors", each rejected with "minimal clean style" and "make it black".
- **Window access after a rebuild.** An ad-hoc rebuild or install gets a new code identity. macOS still shows Ciel as enabled, but `AXIsProcessTrusted()` returns false and window commands fail. After any rebuild or install, run a window command on the installed app before you report done. If access is gone, tell the operator to re-grant it (README, Window commands). Never run `tccutil`.
- **Public claims go in the ledger.** A new sentence in the README, the site or the docs about network use, build architecture, full screen handling, Spaces or dictated audio gets a line in `scripts/lint/claims.txt`.
- **Window timing is not instant.** Change the settle timing in `FrameSettle` or `WindowOperationEngine` only with a full `check.sh` run whose window check passed, not skipped.
- **Read each new version in a `bun.lock` change.** The 7 day `minimumReleaseAge` does not hold back a version that the lockfile already has.

## When the operator corrects you

Fix the mistake and encode it as a type, test, lint or mutant in the same change. Add a judgment rule here only when no check can catch it. A judgment rule that the operator has to repeat gets a check, and leaves this file.
