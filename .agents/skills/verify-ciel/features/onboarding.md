# Onboarding

The first launch opens Set Up Ciel. It asks the user to choose a launcher shortcut. Continue then opens the launcher when Ciel has window access, and otherwise the page that asks for it. A start as a login item skips Set Up Ciel and the launcher, but can still show a HUD and a pending What's New.

## Sub-features

- `onboarding-first-launch` opens Set Up Ciel at the Choose a shortcut page on a first launch.
- `onboarding-finish` closes Set Up Ciel and opens the launcher.

## How to get to it (user POV)

- Open Ciel for the first time. Driven by **First launch** and **Finish**.
- Choose Open Ciel in the menu of the menu bar icon, or open Ciel again, before setup is done. Set Up Ciel opens again. Not covered: the journey finishes setup at once.
- Choose Command-Space or Record Shortcut… in the shortcut menu, or use the Spotlight card. Not covered: a new shortcut can open System Settings when Spotlight holds it, so the journey keeps Control-Option-Space.
- Close Set Up Ciel with its close button. That also finishes setup. Not covered: the journey finishes by Continue.
- Press Open Settings… on the access page, or grant window access while it shows. Not covered: it opens System Settings, see Gotchas.

## Driving it with ciel-verify.sh

Preconditions:

- `ciel-verify.sh launch --fresh` printed `PASS launch`, so the verify copy has no saved settings.

- **First launch.** Run `ciel-verify.sh wait-for 'Choose a shortcut' 5`. The `Set Up Ciel` window shows the `Choose a shortcut` page.
- **Finish.** Run `ciel-verify.sh click 'Set Up Ciel' 'Continue'`. With window access, Set Up Ciel closes and the launcher opens. Without it, the `Allow window control` page opens, and the journey presses `Not Now`, which opens the launcher.
- **Proof.** `journey onboarding` saves `onboarding.ax.txt`, `onboarding.png` and `onboarding-done.ax.txt`.

## Gotchas

- `Open Settings…` on the access page opens System Settings. Never press it unless the change under test is about access.
