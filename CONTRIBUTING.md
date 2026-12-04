# Contributing to Ciel

Ciel is a small native macOS app. Keep search fast and the interface clear.

Use macOS 14 or later, a Swift 6 toolchain and [bun](https://bun.sh), which installs the JavaScript lint tools. Install Xcode or Apple's Command Line Tools. `scripts/check-fast.sh` needs `swift` 6.1 or later on Linux too: `scripts/lint/lint-wrappers.sh` builds the SwiftSyntax lint of `scripts/lint/wrappers` once per clone, in `.git/ciel-lint-wrappers`, which takes some minutes. Run:

```sh
bash scripts/check.sh
```

`bash scripts/check-fast.sh` runs the checks that need no macOS, and the pre-push hook runs it. `bun install` turns on the hooks of `.githooks`, which need [gitleaks](https://github.com/gitleaks/gitleaks#installing).

Native UI checks run under a separate bundle identifier, so they do not change your installed Ciel preferences, and `--unit-only` skips them. The window check moves only temporary test windows. It needs Accessibility access for the app that runs `check.sh`, such as your terminal. Without access it is skipped locally, and CI fails.

Format with `bash scripts/format.sh`. After a `uses:` change in a workflow, run `gh actions-lock` and commit `.github/workflows/actions.lock`. The `check-fast` CI job checks the lock, and `scripts/check-fast.sh` does not.

`bash scripts/coverage.sh` writes a coverage summary to `.build/coverage/summary.md` and an HTML report to `.build/coverage/html`. `bash scripts/benchmark.sh --help` lists the search benchmark options. Compare only with a passing report from the same Mac and toolchain.

Deploy the site with `cd site && bun install --frozen-lockfile && bun run deploy`. The deploy needs Node.js 22.23 or later on the `PATH`, because wrangler loads its config with Node.

Explain the problem, the change, and the checks in each pull request. Add a test when a behavior change needs regression coverage. Include a screenshot for interface changes.

See the [design system](docs/design-system.md) and [release guide](docs/releasing.md).
