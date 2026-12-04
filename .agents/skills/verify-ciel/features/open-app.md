# Open an app

Return on an app result closes the launcher, then asks macOS to open that app and bring it to the front. Ciel remembers the pick, so the same query ranks that app higher next time.

## Sub-features

- `open-app-return` opens the selected app with Return.
- `open-app-click` opens an app with one click on its row.
- `open-app-close` closes the launcher before Ciel asks macOS to open the app.
- `open-app-rescan` reloads the app list with the Rescan Applications command or the menu item.

## How to get to it (user POV)

- Open the launcher, type part of an app name, and press Return. Driven by **Open**.
- Click an app row. Driven by **Click**.
- Type `rescan applications` in the launcher and press Return. Driven by **Rescan**.
- Choose Rescan Applications in the menu of the menu bar icon. Driven by **Rescan menu**.
- Press Command-1 to Command-9 on an app row, or click Rescan Applications or press its Command-number. Not covered: the journey opens apps by Return and one click, and runs Rescan by Return and the menu.

## Driving it with ciel-verify.sh

Preconditions:

- The launcher is open after `launch`.
- TextEdit and Calculator are installed (they ship with macOS) and are not running. The journey fails at once when one runs, because then Return or the click proves nothing.

- **Find.** Close and reopen the launcher, then type `textedit`. Run `ciel-verify.sh press escape`, `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type textedit` and `ciel-verify.sh wait-for 'TextEdit' 10`. The journey fails unless the first row is `TextEdit` and it is selected.
- **Open.** Press Return. Run `ciel-verify.sh press return`, then `ciel-verify.sh wait-gone 'Search apps and commands' 5`. A new `TextEdit` process runs, the launcher closes, and within 10 s `TextEdit` is the front app. The journey checks again just before Return that TextEdit is not running, and saves the new pid before it checks the launcher, so cleanup in CI stops it even when a later step fails.
- **Rescan.** Run `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type "rescan applications"` and `ciel-verify.sh press return`. Within 3 s the tree shows `Refreshing applications`, and the launcher closes.
- **Click.** Run `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type calculator`, `ciel-verify.sh wait-for 'AXCell description="Calculator, ' 10` and `ciel-verify.sh click-row 'Calculator, '`. One click opens Calculator, closes the launcher, and brings Calculator to the front within 10 s. The journey saves the Calculator pid for cleanup, as for TextEdit.
- **Rescan menu.** Run `ciel-verify.sh wait-gone 'value="Refreshing applications"' 5` so the message from Return is gone, then `ciel-verify.sh menu "Rescan Applications"`. Within 3 s the tree shows `Refreshing applications`.
- **Proof.** `journey open-app` saves `open-app-results.ax.txt`, `open-app.png`, `open-app-click.png` and `open-app-rescan-menu.ax.txt`.

## Gotchas

- The Rescan step proves that the command runs and shows its message. It does not prove that a newly installed app shows up.
- TextEdit opens its Open dialog at launch. That is TextEdit's behavior, not a Ciel failure.
- `click-row` reads the place of the row through System Events, then posts a real mouse click at its middle with `click-at.js`, only when the accessibility hit test at that point gives the copy. The `click at` command of System Events sends no mouse event. A row with no click action fails it, and only this step finds that.
- In CI, cleanup stops TextEdit and Calculator by the pid the journey saved, after it checks that the pid still runs the same executable. On your Mac it leaves TextEdit and Calculator running and prints their pids, because the app that Return used can be one you opened.
