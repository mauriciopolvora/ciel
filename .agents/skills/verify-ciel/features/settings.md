# Settings

Ciel Settings is one black window with a sidebar of four sections: General (startup, animations, the menu bar icon, updates, Accessibility and the About link), Shortcuts (the launcher shortcut and one recorder for each window command), Files (file search) and Dictation (speech to text). Command-1 to 4 choose a section, and so do the up and down arrows on a focused sidebar row. The window keeps one size for every section, and a section such as Shortcuts scrolls when the window is shorter than its content. Command-Comma in the launcher opens it on the launcher's screen, and Window Shortcuts… in the menu of the menu bar icon opens it on Shortcuts.

## Sub-features

- `settings-open` opens Ciel Settings with Command-Comma from the launcher.
- `settings-version` shows the running version, its build and the short git commit it was built from as the value of the `Version` row, such as `0.8.0 (2612031200) · a903d77`.
- `settings-close` closes it with the close button.
- `settings-command` opens it with the Ciel Settings command in the launcher.
- `settings-guide` and `settings-about` open Ciel Keyboard Guide and About Ciel from their buttons and from the menu of the menu bar icon. `settings-shortcuts` shows the Launcher shortcut recorder and the window command rows from a click on Shortcuts. `settings-files` shows the Files section from a click on it, and a click on General comes back.

## How to get to it (user POV)

- Press Command-Comma while the launcher is open. Driven by **Open**.
- Choose Settings…, Keyboard Guide… or About Ciel… in the menu of the menu bar icon. Driven by **Menu**.
- Type `ciel settings` in the launcher and press Return. Driven by **Command**.
- Click Keyboard Guide… or About Ciel… on General. Driven by **Guide** and **About**.
- Click Shortcuts, Files or General in the sidebar. Driven by **Sections**.
- Choose Window Shortcuts… in the menu of the menu bar icon. Ciel Settings opens on Shortcuts. Driven by **Shortcut** in [window-commands.md](./window-commands.md).
- Click the Ciel Settings row or press its Command-number in the launcher, press Command-1 to Command-4, press an arrow on a sidebar row, click Dictation or use its controls, flip a General switch, press Allow Access…, or use the launcher shortcut recorder. Not covered: the journey reaches each window and section by Return and a click only.
- Run a window command without Accessibility access. Ciel opens Settings and asks for access. Not covered: `doctor` needs the access, so a run never has it denied.
- Choose Check for Updates… in the menu of the menu bar icon, or click its button on General. Not covered: it asks the update feed over the network and can replace the app, so a verify run never chooses it.
- Choose License Notices… in the menu of the menu bar icon. Not covered: it opens the notices file in the default text app, and no journey reads that app back.

## Driving it with ciel-verify.sh

Preconditions:

- The launcher is open after `launch`.

- **Open.** Press Command-Comma. Run `ciel-verify.sh press cmd+comma`, then `ciel-verify.sh wait-for 'Ciel Settings' 5`. The tree shows the `Ciel Settings` window on General, with `Keyboard Guide…`.
- **Version.** The `Version` row of the `Ciel Settings` window shows `value="<CFBundleShortVersionString> (<CFBundleVersion>) · <git rev-parse --short=7 HEAD>"`, read from the Info.plist of the built app. `scripts/build.sh` writes the build number from `scripts/build-number.sh`, the UTC commit time of `HEAD` as `YYMMDDHHMM`. `scripts/build.sh` writes the commit into the app as `CielGitCommit`, only when the repo root is the root of its git checkout, so a build from a source archive shows no commit.
- **Close.** Click the close button. Run `ciel-verify.sh close 'Ciel Settings'`, then `ciel-verify.sh wait-gone 'Ciel Settings' 5`. The window is gone.
- **Command.** Run `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type "ciel settings"` and `ciel-verify.sh press return`. `Ciel Settings` opens and the launcher closes.
- **Guide.** Run `ciel-verify.sh click 'Ciel Settings' 'Keyboard Guide…'`. `Ciel Keyboard Guide` opens and lists `Change search category`. Close it.
- **Sections.** `ciel-verify.sh tab 'Ciel Settings' 'Shortcuts'` shows the recorder `AXButton title="⌃⌥Space" description="Launcher shortcut"` and `description="Left Half shortcut"`. `ciel-verify.sh tab 'Ciel Settings' 'Files'` shows `Rebuild Index` and `Last searches`. `ciel-verify.sh tab 'Ciel Settings' 'General'` comes back.
- **About.** Run `ciel-verify.sh click 'Ciel Settings' 'About Ciel…'`. `About Ciel` opens. Close it and Ciel Settings.
- **Menu.** Run `ciel-verify.sh menu "Settings…"`: `Ciel Settings` opens. Close it. Run `ciel-verify.sh menu "Keyboard Guide…"`: `Ciel Keyboard Guide` opens. Close it. Run `ciel-verify.sh menu "About Ciel…"`: `About Ciel` opens. Close it.
- **Proof.** `journey settings` saves `settings.ax.txt`, `settings.png`, `settings-guide.ax.txt`, `settings-guide.png`, `settings-shortcuts.ax.txt`, `settings-shortcuts.png`, `settings-files.ax.txt`, `settings-files.png`, `settings-about.ax.txt`, `settings-menu.ax.txt`, `settings-menu-guide.ax.txt` and `settings-menu-about.ax.txt`.

## Gotchas

- Changing a shortcut here can open System Settings when Spotlight holds it. Leave the shortcuts as they are unless the change under test is about them. The window-commands journey sets Left Half to Control-Option-Command-J, which nothing else holds.
- Command-W does not close Settings. Ciel runs without a main menu, so no Close item takes the shortcut. Use the close button, as a user does.
