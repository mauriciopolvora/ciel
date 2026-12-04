# Contributing to Ciel

Ciel is a small native macOS app. Keep search fast and the interface clear.

Use macOS 14 or later, a Swift 6 toolchain and [bun](https://bun.sh), which installs the JavaScript lint tools. Install Xcode or Apple's Command Line Tools. `scripts/check-fast.sh` needs `swift` 6.1 or later on Linux too: `scripts/lint/lint-wrappers.sh` builds the SwiftSyntax lint of `scripts/lint/wrappers` once per clone, in `.git/ciel-lint-wrappers`, which takes some minutes. Run:

```sh
bash scripts/check.sh
```

Native UI checks run only under a separate bundle identifier. They do not change your installed Ciel preferences. Use `bash scripts/check.sh --unit-only` when you do not need native UI checks. Unit tests need no Accessibility access. The window check moves only temporary test windows. It needs Accessibility access for the app that runs `check.sh`, such as your terminal. Without access it is skipped locally, and CI fails.

[AGENTS.md](AGENTS.md) lists the check and test commands and where each area is checked. Agents read AGENTS.md as their instructions.

`bash scripts/coverage.sh` writes a coverage summary to `.build/coverage/summary.md` and an HTML report to `.build/coverage/html`. `bash scripts/benchmark.sh --help` lists the search benchmark options. Compare only with a passing report from the same Mac and toolchain.

Deploy the site with `cd site && bun install --frozen-lockfile && bun run deploy`. The deploy needs Node.js 22.23 or later on the `PATH`, because wrangler loads its config with Node.

Format TypeScript and JavaScript changes with `bun run format`. `check-fast.sh` runs `oxfmt --check`. Format Swift changes before running checks:

```sh
swift format format --in-place --recursive Sources Tests scripts/GenerateIcon.swift scripts/release/GenerateDMGBackground.swift scripts/release/VerifyUpdate.swift scripts/lint/wrappers Package.swift
```

After a `uses:` change in a workflow, run `gh actions-lock` and commit `.github/workflows/actions.lock`. `scripts/check-fast.sh` does not check the lock. The `check-fast` CI job checks it.

Use the tokens in `Sources/Ciel/App/DesignSystem.swift`. `check.sh` runs `scripts/lint/lint-colors.sh`, which fails on a color, text label, native switch or checkbox, or standard About panel built outside that file and names the replacement. Put a needed exception on the offending line as `// color-lint: allow until YYYY-MM-DD, approved by <human>: <reason>`. Check light and dark appearance. Check Reduce Motion, Reduce Transparency, and Increase Contrast. Keep keyboard input, selection, and resizing immediate. Use native controls when possible.

Keep AppKit state on the main actor. Keep blocking filesystem and Accessibility work on their worker executors. Pass immutable values across boundaries. The package uses Swift 6 language mode. Do not disable concurrency checking to resolve an ownership problem.

Explain the problem, the change, and the checks in each pull request. Add a test when a behavior change needs regression coverage. Include a screenshot for interface changes. Do not commit `.build`, `dist`, credentials, personal preferences, or signing certificates.

See the [design system](docs/design-system.md) and [release guide](docs/releasing.md).
