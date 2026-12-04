# Ciel design system

Ciel opens as one empty black input box. Nothing but the caret shows until the user types. The direction is Ink: type does the work. Brightness, size and the face show where you are and what matters. Boxes, fills and color do not. Sizes, faces and durations live in the code (`Theme` and `Motion` in `Sources/Ciel/App/DesignSystem.swift`, and `TypeSystem.swift`), and `scripts/lint/lint-colors.sh` fails on a color, font or control made outside them.

- Keep the UI minimal and black. Add no chrome, color, text, counts, hints, tabs or controls unless the operator asks. Every surface is opaque and dark in both appearances. App icons keep their own colors.
- Selection is brightness, never a filled box: the chosen row has text gray type and a 2 pt rule in the left margin. Red (`Theme.blocked`) is only for missing access, and each red line has its one-click fix next to it (Allow Access… or Open Settings…).
- No cards and no filled or bezeled buttons. A button is a `TextButton.link`. A group of settings is rows with hairlines and no fill. The voice face draws section titles, empty and blocked notes and large counts.
- Text that does not fit truncates or wraps, with its whole text in its tooltip.
- Motion is short, eases out, never blocks input and answers only the pointer. Keyboard actions never animate. With Reduce Motion on, a pointer action keeps only the fades.
- Use native text editing, focus and accessibility labels. Check light and dark appearance, Reduce Motion, Reduce Transparency and Increase Contrast.
- Keep the cloud painting in the app icon and the disk image, out of the daily interface. `scripts/release/dmg.sh` builds the disk image window: ![The Ciel disk image window](../assets/dmg-window.png)
