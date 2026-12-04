# What's New

After an update to a version with an entry in `Resources/WhatsNew/whats-new.json`, Ciel opens What's New in Ciel once at launch. For 7 days after that launch, the empty launcher shows one row, `What's New in Ciel <version>`, selected. Return opens What's New in Ciel again, and after that the row is gone for that version. While the row shows, typing `what's new` or `new` also finds it. When a Sparkle check in the last 3 days found a build with a higher build number, the row reads `Update to Ciel <version>` instead, and Return starts a manual Sparkle check, which opens Sparkle's update window. A check that finds no update, or a feed that answers HTTP 404 or 410, removes it. While Sparkle cannot start a check (one already runs), the update row is not offered, and Return on it keeps the launcher open and shows the row that is left.

## Sub-features

- `whats-new-launch` opens What's New in Ciel at launch after an update.
- `whats-new-row` shows the What's New row as the only row of the empty launcher, selected.
- `whats-new-open` opens What's New in Ciel with Return on the row and closes the launcher.
- `whats-new-gone` shows the empty launcher with no row after the row was opened.

## How to get to it (user POV)

- Update Ciel to a version with an entry and open it. Driven by **Launch**.
- Close What's New in Ciel, then press Control-Option-Space within 7 days. The row is the one selected row. Press Return. Driven by **Row** and **Open**.
- Open the launcher from the menu or by opening Ciel again, type `new`, click the row or press Command-1, or scroll What's New in Ciel with the keys. Not covered: the journey opens the launcher with Control-Option-Space and the row with Return.
- Press Continue, Return or Escape in What's New in Ciel. Not covered: the journey closes it with the close button.
- Press Return on the `Update to Ciel <version>` row. Not covered: it needs a newer appcast, see Gotchas.

## Driving it with ciel-verify.sh

Preconditions:

- No other Ciel runs. Only `journey whats-new` sets up the update, inside its own launch: the copy runs as the first version in `whats-new.json`, its defaults say 0.0.0 was the last version seen, so the update counts whatever version the build has, and the launch is ready when the What's New in Ciel window shows.

- **Launch.** The tree shows `AXWindow title="What's New in Ciel"`. Run `ciel-verify.sh close "What's New in Ciel"`.
- **Row.** Run `ciel-verify.sh press ctrl+opt+space`, then `ciel-verify.sh wait-for "AXCell description=\"What's New in Ciel 0\.8\.0\"" 5` with the version of the copy. The list has one row, and it is selected. The tree names it once, on the `AXCell`.
- **Open.** Run `ciel-verify.sh press return`. `What's New in Ciel` opens and the launcher closes.
- **Gone.** Close What's New in Ciel, open the launcher, then `wait-gone` on the same row. A complete tree of the launcher has its search field and 0 rows.
- **Proof.** `journey whats-new` saves `whats-new-launcher.ax.txt`, `whats-new-launcher.png` (the launcher with the row), `whats-new-window.ax.txt`, `whats-new-window.png`, `whats-new-gone.ax.txt` and `whats-new-gone.png` (the empty launcher with no row).

## Gotchas

- The update row needs a real appcast with a newer version, so no journey drives it. `LauncherNoticesTests` and `WhatsNewTests` cover it, with Sparkle's result passed in.
- The heading inside What's New in Ciel and the row both contain `What's New in Ciel`. Wait for the window with `AXWindow title=`, and for the row with `AXCell description=`.
