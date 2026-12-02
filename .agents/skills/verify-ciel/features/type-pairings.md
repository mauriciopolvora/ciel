# Type pairings

Ciel draws its text in one of four type pairings. `system` (New York, SF Pro and SF Mono) is the default. The hidden `CielTypePairing` default picks `didone`, `grotesk` or `plex`, and Ciel falls back to `system` when a font does not load. There is no control for it in the app.

## Sub-features

- `type-pairing-launcher` draws the app rows and the file rows of the launcher in the pairing.
- `type-pairing-settings` draws Settings General and Files in the pairing.

## How to get to it (user POV)

- Run `defaults write app.mauriciopolvora.ciel CielTypePairing didone` (or `grotesk`, `plex` or `system`), then quit and open Ciel again.

## Driving it with ciel-verify.sh

Preconditions:

- No other Ciel runs. `journey type-pairings` writes `~/Ciel Verify type/` with `Relatório de reunião ação.md`, `mentoria-coração.pdf` and `Orçamento São João 2027.xlsx`, then starts one copy for each pairing with `CIEL_TYPE_PAIRING` set.

- **Apps.** The journey types `s`, which lists only apps, and saves `type-<pairing>-launcher-apps.png`.
- **Files.** It opens the launcher again, types `ao`, waits for the three file rows and saves `type-<pairing>-launcher-files.png` and its tree.
- **Settings.** Command-Comma opens Settings on General, then the journey clicks Files. It saves `type-<pairing>-settings-general.png` and `type-<pairing>-settings-files.png`.

## Gotchas

- A pairing that does not load draws `system`, so compare the screenshots, not only the PASS lines.
- The file names have accents and a cedilla on purpose: they show the kerning of each face on non-ASCII text.
