# Ciel verification map

This directory is the maintained source for verifying what a Ciel user sees. Read this index, then use the matching feature file as the recipe. Every app command runs from the repo root through `bash .agents/skills/verify-ciel/scripts/ciel-verify.sh`, written `ciel-verify.sh` below. The site has its own driver, Playwright Test, in [site.md](./site.md).

## Baseline preconditions for the app

- `dist/Ciel.app` is built from the commit under test (`bash scripts/build.sh`).
- No other Ciel is running. `launch` refuses to start next to one.
- The terminal has Accessibility and Screen Recording access.
- `ciel-verify.sh doctor` prints only `ok` lines.

## Driving conventions

- Start each recipe from a new `launch`. A `journey` does this for you.
- Find elements by the accessibility labels in SKILL.md, never by coordinates or row order.
- Wait with `wait-for` or `wait-gone`, never a fixed sleep. Results update as the catalog loads.
- Keep queries literal. The search matches titles and keywords, so a changed query proves a different thing.

## Proof and skip reporting

- Each journey saves the accessibility trees, screenshots and readbacks that its feature file names, under `.build/verify/evidence/latest/`.
- A side effect outside Ciel (an app that opened, a window that moved) is read back from that app, not from Ciel.
- Report a step that cannot run with the command you ran and the unmet precondition. Never report it as verified through another path.

## Feature entry contract

Each feature file starts with an H1 and one paragraph on what the user sees. Then four H2 sections in this order: `Sub-features`, `How to get to it (user POV)`, `Driving it with <driver>`, `Gotchas`. The driver is `ciel-verify.sh` for the app and `Playwright Test` for the site. The Driving section starts with `Preconditions:`, then one `- **<Step>.**` bullet for each step. Each entry point ends with `Driven by **<Step>**.` or with `Not covered:` and the missing precondition. `scripts/check-features.mjs` checks this.

## Features

- [Launcher search](./launcher-search.md): the shortcut opens the launcher, typing lists matches, Escape closes it.
- [Open an app](./open-app.md): Return on an app result, or a click on it, opens the app and closes the launcher.
- [File search](./file-search.md): under All, typing also lists matching files below the app rows, and Return opens one.
- [Window commands](./window-commands.md): Return on a window command moves the window that was in front.
- [Settings](./settings.md): Command-Comma or the Ciel Settings command opens Ciel Settings, which opens the guide and About.
- [Onboarding](./onboarding.md): the first launch opens Set Up Ciel, and finishing it opens the launcher.
- [Typography](./typography.md): each role draws Mona Sans, in the launcher and Settings, with file names that have accents.
- [What's New](./whats-new.md): after an update, the empty launcher offers What's New for a week, and Return opens it.
- [Site](./site.md): the site's pages, demo and Download links, as tagged Playwright specs on Linux.
