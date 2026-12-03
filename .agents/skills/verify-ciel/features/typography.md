# Type pairings

Ciel draws its text in one of four type pairings. `system` (New York, SF Pro and SF Mono) is the default. The hidden `CielTypePairing` default picks `didone`, `grotesk` or `plex`, and Ciel falls back to `system` when a font does not load. There is no control for it in the app.

## Sub-features

- `type-pairing-launcher` draws the app rows and the file rows of the launcher in the pairing.
- `type-pairing-settings` draws Settings General and Files in the pairing.

## How to get to it (user POV)

- Run `defaults write app.mauriciopolvora.ciel CielTypePairing didone` (or `grotesk`, `plex` or `system`), then quit and open Ciel again.

## Driving it with ciel-verify.sh

Preconditions:

- No other Ciel runs. `journey type-pairings` takes the run lock and checks that no other Ciel runs before it writes anything. Then it makes a new `~/Ciel Verify type <run id>/` with `Relatório de reunião ação.md`, `mentoria-coração.pdf`, `Orçamento São João 2027.xlsx` and 1200 notes, and starts one copy for each pairing with `CIEL_TYPE_PAIRING` and `CIEL_TYPE_DIR` set. The copies run under the same lock. Each copy searches only that folder, so the three files are the only file rows and the count has four digits. The journey deletes that folder when it ends, also after a failure, and no other folder.

- **Fonts.** At launch Ciel writes `type pairing <name> (asked <name>): voice <family>, number <family>, ...` to `ciel.log`. Before any capture, the journey fails unless the pairing is the one it asked for (a pairing that does not load names `system`) and each role draws its bundled family: `didone` draws Bodoni Moda for voice and number, `grotesk` draws Mona Sans VF and Mona Sans Mono VF, and `plex` draws IBM Plex Mono and IBM Plex Sans. A `CielTypePairing` value that names no pairing shows as `asked unknown`. Each time Settings Files lays out with other fonts, Ciel writes `type drawn: files count <font>, files note <font>` to `ciel.log`. Each font is its family, `italic` when it is italic, its size and its variation axes, from the fonts set on the hero count and on the italic "Stays on this Mac" note. After the Files capture the journey fails unless `didone` draws both in Bodoni Moda with an italic note, `grotesk` draws both in Mona Sans VF with the count at `wdth 125 wght 300`, `plex` draws both in IBM Plex Mono with an italic note from IBM Plex Mono Italic, and `system` draws the count in New York (`.AppleSystemUIFontSerif`) with an italic note. A face that has no italic member, such as Mona Sans VF, draws the note upright.
- **Apps.** The journey types `ao`, waits for the three file rows, and saves `type-<pairing>-launcher.ax.txt` and `type-<pairing>-launcher-apps.png`, which shows the app rows at the top.
- **Files.** It counts the rows, presses Down to the last row, checks that a file row is selected, and saves `type-<pairing>-launcher-files.png`.
- **Settings.** Command-Comma opens Settings on General, then the journey clicks Files. It saves `type-<pairing>-settings-general.png` and `type-<pairing>-settings-files.png`.

## Gotchas

- A one-letter query lists up to 60 rows. In CI, no read of that tree ended within the 20 s limit of `osascript`, so keep the query at two letters. With two letters a full read can still take 20 s, so read the selected row with `launcher_rows`, not with a snapshot.
- With the whole home folder, other files that contain `ao` (the CodeQL tools on a CI runner) push one of the three out of the 5 file rows.
- The file names have accents and a cedilla on purpose: they show the kerning of each face on non-ASCII text.
- `journey type-pairings` fails before it writes its fixture when a Ciel from this script or another Ciel still runs. Run `cleanup` or quit it first.
