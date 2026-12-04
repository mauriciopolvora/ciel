# Typography

Ciel draws its text in the bundled Mona Sans: Mona Sans VF for text, light at `wdth 125` for the voice and the large numbers, and Mona Sans Mono VF for the readouts. System menus, such as the shortcut menu with Replaces Spotlight, use the menu font. When a bundled face does not load, that role falls back to the system font. There is no control for it in the app.

## Sub-features

- `typography-launch` names the family of each role at launch.
- `typography-launcher` draws the app rows and the file rows of the launcher, with file names that have accents and a cedilla on purpose: they show the kerning of Mona Sans on non-ASCII text.
- `typography-settings` draws Settings General and Files, with the Files count in Mona Sans VF at `wdth 125 wght 300`.

## How to get to it (user POV)

- Open Ciel, press Control-Option-Space, type a query, press Down to the last row, press Command-Comma and click Files. Driven by **Fonts**, **Apps**, **Files** and **Settings**.
- Open Set Up Ciel, What's New in Ciel, About Ciel, Ciel Keyboard Guide, or the Shortcuts or Dictation section of Settings. Not covered: the journey checks the fonts of the launcher and of Settings General and Files only.

## Driving it with ciel-verify.sh

Preconditions:

- No other Ciel runs. Only `journey typography` writes its fixture, inside its own launch: it takes the run lock and checks that no other Ciel runs before it writes anything. Then it makes a new `~/Ciel Verify type <run id>/` with `Relatório de reunião ação.md`, `mentoria-coração.pdf`, `Orçamento São João 2027.xlsx` and 1200 notes, and the copy searches only that folder, so the three files are the only file rows and the count has four digits. The journey deletes that folder when it ends, also after a failure, and no other folder.

- **Fonts.** At launch Ciel resolves the family of each role at 13 pt, not from the drawn controls, and writes `type faces: voice <family>, number <family>, body <family>, key <family>, heading <family>, mono <family>` to `ciel.log`. Before any capture, the journey fails unless each role draws Mona Sans VF, and mono draws Mona Sans Mono VF. A face that does not load names the system family. Each time Settings Files lays out with another font, Ciel writes `type drawn: files count <font>`: its family, size and variation axes, from the font set on the large count. After the Files capture the journey reads only the lines from after Command-Comma, and fails unless the count is Mona Sans VF at `wdth 125 wght 300`.
- **Apps.** The journey types `ao`, waits for the three file rows, and saves `typography-launcher.ax.txt` and `typography-launcher-apps.png`, which shows the app rows at the top. Each time the first row shows an app with a new label or font, Ciel writes `type drawn: first app row <label>: <font>`. The journey fails unless the first row of `ao` is an app, and a line from after the query names that row in Mona Sans VF at 16 pt.
- **Files.** It counts the rows, presses Down to the last row, checks that a file row is selected, and saves `typography-launcher-files.png`.
- **Settings.** Command-Comma opens Settings on General, then the journey clicks Files. It saves `typography-settings-general.png` and `typography-settings-files.png`. The role log, the screenshots and the assertion on the Files count font are three separate pieces of proof.

## Gotchas

- A one-letter query lists up to 60 rows. In CI, no read of that tree ended within the 20 s limit of `osascript`, so keep the query at two letters. With two letters a full read can still take 20 s, so read the selected row with `launcher_rows`, not with a snapshot.
- With the whole home folder, other files that contain `ao` (the CodeQL tools on a CI runner) push one of the three out of the 5 file rows.
