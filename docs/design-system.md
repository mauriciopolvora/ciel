# Ciel design system

Ciel opens as one empty black input box. Nothing but the caret shows until the user types.

- Keep the UI minimal and black. Add no chrome, color, text, counts, hints, tabs or controls unless the operator asks.
- Every surface is opaque and dark, in macOS light and dark appearance. App icons keep their own colors, and an error uses system red with its message.
- Use only the gray tokens in `Sources/Ciel/App/DesignSystem.swift`. Colors, labels, switches and the About panel styling come from that file; `Sources/Ciel/App/AboutController.swift` owns the About panel itself. `scripts/lint/lint-colors.sh` fails on one built anywhere else and names the token to use.
- Keep keyboard actions immediate: opening, closing, typing, selection and resizing never animate. Use motion only for pointer feedback (120 ms opacity), status message fades, the Spotlight guide's checkbox loop, the Accessibility drag card trail, the dictation pills and, in Settings, the sidebar selection fill after a click (200 ms ease out) with the section fading in (150 ms opacity), the access banner collapse (320 ms height, 200 ms opacity), the ⓘ tip (150 ms fade and scale from 0.97), a gated switch that springs back after a click (420 ms spring) and the Download nudge (360 ms ease out, one scale up and back with a 2 pt shift) with its ring (900 ms). From the keyboard, or with Reduce Motion or the app's animation switch off, the switch stays off, VoiceOver says to download the model first, and only the ring shows.
- Settings is one window of a fixed size: a 180 pt sidebar of 30 pt rows (General, Shortcuts, Files, Dictation) on the group gray with a hairline right edge, then a 600 pt column with the section title (20 pt semibold) above the section. The selected row has the selection gray fill (7 pt radius) and text gray; the others use secondary gray. The window keeps its size when the section changes, and a taller section scrolls.
- Use native text editing, focus and accessibility labels. Check light and dark appearance, Reduce Motion, Reduce Transparency and Increase Contrast.
- Keep the cloud painting in the app icon and the disk image, out of the daily interface. `scripts/release/dmg.sh` builds the disk image window below.

![The Ciel disk image window](../assets/dmg-window.png)
