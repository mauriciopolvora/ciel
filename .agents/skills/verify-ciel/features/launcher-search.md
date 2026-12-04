# Launcher search

The launcher is a black panel with one search field. Control-Option-Space opens and closes it from any app. Typing lists matching apps and commands at once, and, with Search files on, files under All for 2 or more characters. The empty launcher shows at most one notice row, under All, see [whats-new.md](./whats-new.md). Escape closes it.

## Sub-features

- `search-open` opens the launcher with the shortcut, focused on the search field.
- `search-match` lists the matching rows for a query.
- `search-category` changes the category with Tab: All, Apps, Windows, then All again.
- `search-no-match` lists no rows for a query that matches nothing.
- `search-close` closes the launcher with Escape.

## How to get to it (user POV)

- Press Control-Option-Space in any app, type, press Tab to change the category and Escape to close. Driven by **Open**, **Match**, **Category** and **Close**.
- Choose Open Ciel in the menu of the menu bar icon. Driven by **Menu**.
- Open Ciel from Applications while it runs. Driven by **Open again**.
- Press Down to move the selection to a lower row. Driven by **Files** in [typography.md](./typography.md).
- Press Up, Shift-Tab or a Command-number, click the category button, drag the panel (Option turns off the snap), press the shortcut again to close it, or click outside it to close it. Not covered: the journey moves the category by Tab and closes the launcher by Escape.
- Open Ciel from Applications when it does not run, or start it as a login item. Not covered: `launch` starts the binary with `nohup`, not through Launch Services, and a login item start shows no launcher.

## Driving it with ciel-verify.sh

Preconditions:

- `ciel-verify.sh launch` printed `PASS launch`, so the launcher is open.

- **Close.** Press Escape. Run `ciel-verify.sh press escape`, then `ciel-verify.sh wait-gone 'Search apps and commands' 5`. The launcher window is gone.
- **Open.** Press the shortcut. Run `ciel-verify.sh press ctrl+opt+space`, then `ciel-verify.sh wait-for 'Search apps and commands' 5`. The search field is back.
- **Match.** Type `left half`. Run `ciel-verify.sh type "left half"`, then `ciel-verify.sh wait-for 'AXCell description="Left Half, ' 5`. The tree lists a `Left Half` row.
- **Category.** Press Tab three times. Run `ciel-verify.sh press tab` and `ciel-verify.sh wait-for 'Search category: Apps' 5`: the `Left Half` row is gone. A second Tab gives `Search category: Windows` and `Left Half` is back. A third gives `Search category: All` with `Left Half` listed. The journey saves `launcher-search-windows.ax.txt`.
- **No match.** Type `zzqx` after it. Run `ciel-verify.sh type zzqx`, then `ciel-verify.sh wait-for 'value="No matches"' 15` (it waits for the file search, and the first file index can take 10 s). The tree shows `No matches` and no `AXRow`.
- **Menu.** Close the launcher, then choose Open Ciel. Run `ciel-verify.sh press escape`, `ciel-verify.sh menu "Open Ciel"` and `ciel-verify.sh wait-for 'Search apps and commands' 5`. The launcher opens.
- **Open again.** Close the launcher, then open the running copy again, as a click in Applications does. Run `ciel-verify.sh press escape`, `ciel-verify.sh open-again` and `ciel-verify.sh wait-for 'Search apps and commands' 5`. The launcher opens.
- **Proof.** `journey launcher-search` saves `launcher-search.ax.txt`, `launcher-search.png`, `launcher-search-no-match.ax.txt`, `launcher-search-menu.ax.txt` and `launcher-search-open-again.ax.txt`.

## Gotchas

- The launcher opens at launch, so the first shortcut press would close it. Press Escape first, as the journey does.
- App rows come from a catalog that loads after launch. Wait for an app row; window command rows are there at once.
