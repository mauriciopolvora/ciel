---
name: verify-ciel
description: The Verify recipe of Ciel. Drives the real Ciel macOS app the way a user does (the launcher shortcut, the menu bar icon, clicks, typing, Settings, onboarding), drives the site with Playwright, and gives a PASS, FAIL or BLOCKED verdict with accessibility trees and screenshots as evidence. Use to verify a Ciel PR that you did not write, to prove a Ciel change in the built app, or to screenshot a Ciel screen.
---

# Verify Ciel

Ciel is a menu bar launcher for macOS. A user presses Control-Option-Space, types, and presses Return to open an app or run a window command. This skill drives a disposable copy of the built app with System Events, reads its windows through the accessibility tree, and saves the proof. The site in `site/` is a Cloudflare Worker that Playwright Test drives on Linux.

Verify is an agent that drives the change and gives a verdict. The verifier did not write the PR, and it runs on a different model from the author. The owning thread starts it once, when `gate` is green on the head, each review round that the PR needs has ended, no finding with evidence is open and no push is planned, so the verifier never waits on CI. The owning thread does not merge a product PR until a Verify verdict says PASS for the head. Verify is not a GitHub check: `gate` is the only required check. Every command runs from the repo root, and `ciel-verify.sh` below is `bash .agents/skills/verify-ciel/scripts/ciel-verify.sh`.

Agent hosts run Linux. There the app journeys run only in CI: the `Drive the built app with verify-ciel` step of the `check` job in `.github/workflows/checks.yml` runs `journey all` on the head and uploads the `Ciel-verify-evidence` artifact. When the `passed` job finds a pass of `check` on the same input files (`scripts/job-inputs.sh`), the job skips, and its step summary names the run that passed: read the evidence of that run. When that evidence expired, start a manual run with `gh workflow run checks.yml --ref <branch>`, which runs every job in full. To drive a step that no journey has, add it to the journey in the PR and let CI run it.

## Launch

1. Build: `bash scripts/build.sh`. It writes `dist/Ciel.app` and the `HEAD` commit as `CielGitCommit`. Build again after each source change.
2. Start the copy: `ciel-verify.sh launch`. Add `--fresh` to see onboarding.

`launch` copies `dist/Ciel.app` to `.build/verify/CielVerify.app` with the bundle id `app.mauriciopolvora.ciel.verify`, so it has its own defaults and caches, never those of the installed Ciel. It turns off the update checks and, without `--fresh`, marks onboarding done. It is ready when the tree shows `Search apps and commands` (or `Set Up Ciel` with `--fresh`), and it prints `PASS launch pid <pid>, evidence in <dir>`.

`launch` refuses to start while another Ciel runs, or while another run holds the lock on `.build/verify/run.lock`. Two copies fight over Control-Option-Space. Ask the operator to quit their Ciel. Never quit it for them.

## Doctor

Run `ciel-verify.sh doctor`. Each line is `ok`, `note` or a `FAIL` that names the fix. It passes only when the process is the copy that this script started, with the verify bundle id, the build was made from the `HEAD` that you drive (`CielGitCommit`), the terminal has Accessibility access, and Ciel shows no `Launcher shortcut unavailable`. A `note` says that `Sources`, `Resources` or the package files have changes that `HEAD` does not have, which the build can hold.

Run Doctor before the first drive, after each failed drive, and before the second try of a FAIL. `journey` runs it after `launch`, and runs it again when a step fails. When Doctor fails because this skill is wrong (a renamed label, a moved window), write it under Notes: that is drift for the maintenance pass, not a bug of the PR. When Doctor or a step fails because of the host (a full disk or quota, a `$TMPDIR` you cannot write, a missing tool or login, no Accessibility access, a CI run that cannot start), stop and post `Verify: BLOCKED` with the command and its error. A host fault is not a FAIL of the PR and not a flaky test, so do not retry it until it passes. The copy uses the Accessibility grant of the terminal, never the grant of the installed Ciel. Never run `tccutil`.

## Browser tests

The site has tagged Playwright Test specs in `e2e/`. The `verify` job of `checks.yml` runs the `@critical` tests and the tests of the site features that the PR changes, through `gate`. `nightly.yml` runs every test. [features/site.md](features/site.md) has the tags and the commands. The app has no browser tests.

## Drive

1. Find the scope from the full diff. An app feature is in the scope when the diff changes code that it runs, shared code (`Sources/CielCore`, `Sources/Ciel/App`), the build or `Resources`. A site feature is in the scope when the diff changes a file of its tag in [features.json](features.json). When you cannot rule a feature out, it is in the scope.
2. For each feature, read its file in `features/`. [features/README.md](features/README.md) maps each feature to its file.
3. Run each app feature with `ciel-verify.sh journey <feature>` on a Mac, or read its lines in CI. `journey all` runs `launcher-search`, `open-app`, `file-search`, `window-commands`, `settings`, `onboarding`, `typography` and `whats-new`, each in a new copy. Each step prints a `PASS` line. The first failure prints one `FAIL` line, runs Doctor, exits 1, and cleans up.
4. Drive each entry point that the feature file lists, not only the easiest one. Each entry point names the step that drives it, or says `Not covered:` with the missing precondition.
5. Use the path of a real user: the shortcut, the menu bar icon, a click, the keys. Never call a check mode (`--ui-test` and the others in `check.sh`) or write defaults that a user cannot set, other than the onboarding and update keys that `launch` sets.
6. Never make a step easier so that it passes: no longer wait, no looser regex, no other entry point. When a step needs what the run does not have (a microphone, the network), write it under Not covered.
7. Read back each side effect from outside Ciel: the app that opened, the frame of the window that moved.
8. Stop after about 10 minutes. Write what you did not reach in the verdict.

Find elements by the labels Ciel sets, never by coordinates or row order. The search field is `Search apps and commands`, each result row is an `AXCell` named `<title>, <subtitle>`, or only `<title>` for a row with no subtitle (the update and What's New rows), and the category button is `Search category: <name>`. The windows are `Ciel` (the launcher), `Ciel Settings`, `Ciel Keyboard Guide`, `About Ciel`, `Set Up Ciel` and `What's New in Ciel`.

The commands below refuse to send input when the copy is not running or another Ciel runs:

| Command | What it does |
| --- | --- |
| `press ctrl+opt+space` | The launcher shortcut. Also `escape`, `return`, `tab`, `down`, `up`, `cmd+comma`, `ctrl+opt+cmd+j` |
| `type "left half"` | Types into the focused field |
| `menu "Open Ciel"` | Opens the menu of the menu bar icon and chooses that item |
| `open-again` | Opens the running copy again, as a click in Applications does. Fails when that starts a second copy |
| `click-row 'Calculator, '` | Posts a mouse click at the middle of the first launcher row whose name starts with that text. Refuses when the accessibility hit test at that point gives another app |
| `click 'Ciel Settings' 'Keyboard Guide…'` | Clicks the button with that title in that window |
| `click-labeled 'Ciel Settings' 'Left Half shortcut'` | Clicks the button with that accessibility label in the scroll area of that window |
| `tab 'Ciel Settings' 'Files'` | Clicks that section of the Settings sidebar |
| `close 'Ciel Settings'` | Clicks the close button of that window. Ciel has no main menu, so no Command-W |
| `wait-for 'Left Half' 5` | Waits up to 5 s for a read of the tree to match an extended regex |
| `wait-gone 'Search apps and commands'` | Waits for two full reads in a row that do not match. A failed read never counts as gone |
| `snapshot <name>`, `shot <name>` | Saves the tree, or a screenshot of the screen |

## Coverage

`scripts/check-features.mjs` in `check-fast.sh` fails when a feature file does not have the shape below, when an entry point names no proof or names a step that is not there, when a journey has no feature file, when an app feature file has no journey, and when the index does not list a file. `scripts/check-tags.mjs` covers the site pages and their tags. `VerifyRecipeTests` fails when a window or utility command has no recipe. In the PR that adds a feature or an entry point, add its journey step and its line in the feature file.

Dictation has no feature file. It needs a microphone and the 550 MB speech model, so no journey can drive it. The native checks in `check.sh` cover its pill and the press before the model is ready. A dictation PR writes this under Not covered.

## Feature files

A feature file is for an agent that never saw the app. It starts with an H1 and one paragraph on what a user can do. Then it has these four H2s, in this order:

1. `Sub-features`: one line for each behavior, with a short id, for example `settings-open`.
2. `How to get to it (user POV)`: each way a user gets to the feature. Each line ends with `Driven by **<Step>**.` (a step of the Driving section, or of a linked feature file) or with `Not covered:` and the precondition that is missing.
3. `Driving it with ciel-verify.sh` (`Driving it with Playwright Test` for the site): it starts with `Preconditions:`. Then one bullet for each step, `- **<Step>.**` with the action of the user, the commands, and what you see after it.
4. `Gotchas`: what can waste a run or make its proof wrong.

## Evidence

Each `launch` makes `.build/verify/evidence/<run id>/`, and `.build/verify/evidence/latest` points at it. A journey writes `<step>.ax.txt` (the tree after the action), `<step>.png`, each readback (such as `window-commands.frame.txt`) and `ciel.log`. Keep the action and the state after it for each entry point, not only the last screen. Record no video.

## Verdict

- A FAIL needs the same failure two times, each from a new `launch` (a new `journey` does this).
- Only a bug that a user would hit makes a FAIL: a broken flow, a missing control, a failed readback. A "looks off" note goes under Notes.
- A PASS needs evidence for each feature in the scope. Never report an entry point as verified because a different entry point worked.
- BLOCKED means the host stopped the run, not the PR. It names the fault, the command and its error, and never a secret. The owning thread fixes the host, or reports it and waits. It starts Verify again only when the host works.
- Post the verdict as one PR comment: `## Verify: PASS` (or `FAIL` or `BLOCKED`), `Head:` with the sha and the commit that Doctor read, `Verifier:` with `<model and effort>`, `Scope:`, a table with the columns Feature, Entry point, What I did, What I saw and Evidence, then `Not covered:`, `Notes:` and `Time:`.

A verdict covers one head. After a new commit, verify again the features that it touches. When a FAIL is real, the author first adds a check that fails on the bug (a test, a lint, a journey step), then fixes the bug in the same PR.

## Cleanup

`ciel-verify.sh cleanup` stops the copy by the pid it saved. In CI it also stops each app that a journey started, by its saved pid, after it checks that the pid still runs the same executable. It never stops an app by name. It closes the Finder windows of the folder that `window-commands` made, deletes the copy and its defaults, and keeps `.build/verify/evidence/`. Outside CI it leaves the apps that a journey opened running and prints their pids, because Launch Services can give Return an app that the operator opened. A journey runs cleanup on exit, also after a failure. With `CI=true`, each `shot` first runs `close-alerts.js`, which clicks OK only on the "The file can't be found." alert of CoreServicesUIAgent.

## Maintenance

The weekly Garden runs the Verify maintenance pass of the mauricio-taste test standard on this skill. It edits only this folder.

## Gotchas

- The script needs Accessibility access for the terminal, and the screenshot needs Screen Recording access. GitHub's macOS runners have both.
- System Events types into the key window. Do not touch the Mac while a journey runs.
- When a role, title or description fails to read, the tree ends with `AXReadError`, and `wait-gone` does not count that read. A `value` that fails to read is empty.
- `open-app` and `file-search` fail when TextEdit runs, and `open-app` also when Calculator runs, because then they cannot prove that Ciel opened it. Quit them first.
- `menu` clicks the icon without a wait for the answer, because System Events waits until the menu closes. Then it waits up to 5 s for the item and chooses it. It fails when the menu is open already: `menu-open.js` reads the window list, because the accessibility tree shows the menu of a menu bar icon also when it is closed. On the macOS 15 CI runner the icon does not show in the menu bar and the menu window never opens, so the step cannot wait for that window.
