# Window commands

The launcher lists window commands such as Left Half, Maximize and Center. Return on one moves and resizes the window that was in front when the launcher opened. Ciel never moves its own windows.

## Sub-features

- `window-left-half` puts the front window on the left half of its screen's visible area.
- `window-maximize` fills the visible area of the screen with the front window.
- `window-restore` puts the window back where it was before the last command.
- `window-layouts` puts the front window in each other layout of the visible area (halves, three fourths, quarters, Almost Maximize), and `window-center` centers it at its size, clamped to the visible area. The launcher also lists Minimize, Move to Next Display and Move to Previous Display.
- `window-target` acts on the window that was in front before the launcher opened.

## How to get to it (user POV)

- Open the launcher over a window, type the command name, and press Return. Driven by **Run** and **Each layout, then center**.
- Open the launcher while the active app has no window. The command moves the window in front. Driven by **No active window**.
- Choose Window Shortcuts… in the menu of the menu bar icon, then press a window shortcut that you set there. Driven by **Shortcut**.
- Click Shortcuts in the sidebar of Ciel Settings. Driven by **Sections** in [settings.md](./settings.md).
- Click a window command row or press its Command-number, press Escape or Delete in a recorder, or run Minimize, Move to Next Display or Move to Previous Display. Not covered: the journey runs each layout by Return and sets one shortcut, and the display commands need a second display.

## Driving it with ciel-verify.sh

Preconditions:

- The launcher is open after `launch`.
- The terminal has Accessibility access, which the Ciel copy uses to move windows.

- **Target.** Close the launcher and open a Finder window on a new folder `.build/verify/ciel-verify-<pid>-<random>`, in front, at 700 x 500 points. The journey does this with AppleScript, because the user would have the window open already. The unique name makes sure the readback reads this window, and cleanup closes the Finder windows with that name. It saves the folder before Finder opens it, so cleanup finds the window even when the open step fails. Cleanup keeps the folder, and the next `window-commands` run deletes the old `ciel-verify-*` folders before it opens Finder. The journey reads the frame first and fails unless it reads `layout none`.
- **Run.** Open the launcher, type `left half` and press Return. Run `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type "left half"`, `ciel-verify.sh wait-for 'AXCell description="Left Half, ' 5` and `ciel-verify.sh press return`. The launcher closes.
- **Maximize, then restore.** Run `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type "maximize"` and `ciel-verify.sh press return`. The frame reads `layout maximized`. Then run `ciel-verify.sh press ctrl+opt+space`, `ciel-verify.sh type "restore previous size"` and `ciel-verify.sh press return`. The frame reads `layout left-half` again.
- **Each layout, then center.** Open the launcher before each command, as above: `ciel-verify.sh type "right half"` then `ciel-verify.sh press return`, `ciel-verify.sh type "first three fourths"` then `ciel-verify.sh press return`, `ciel-verify.sh type "last three fourths"` then `ciel-verify.sh press return`, `ciel-verify.sh type "center three fourths"` then `ciel-verify.sh press return`, `ciel-verify.sh type "almost maximize"` then `ciel-verify.sh press return`, `ciel-verify.sh type "top half"` then `ciel-verify.sh press return`, `ciel-verify.sh type "bottom half"` then `ciel-verify.sh press return`, `ciel-verify.sh type "top left quarter"` then `ciel-verify.sh press return`, `ciel-verify.sh type "top right quarter"` then `ciel-verify.sh press return`, `ciel-verify.sh type "bottom left quarter"` then `ciel-verify.sh press return`, `ciel-verify.sh type "bottom right quarter"` then `ciel-verify.sh press return`. After each one the frame reads that layout, for example `layout right-half`. Last, `ciel-verify.sh type "center"` then `ciel-verify.sh press return`, and the frame reads `centered yes` at the size the window had before. Center shrinks a window that is larger than the visible area.
- **Shortcut.** Run `ciel-verify.sh menu "Window Shortcuts…"`. Ciel Settings opens on Shortcuts, and the tree shows `AXButton title="Set shortcut" description="Left Half shortcut"`. Run `ciel-verify.sh click-labeled 'Ciel Settings' 'Left Half shortcut'`: the title reads `Press shortcut…`. Run `ciel-verify.sh press ctrl+opt+cmd+j`: the title reads `⌃⌥⌘J`. Close Settings, bring the Finder window to the front, and press `ctrl+opt+cmd+j` again. The frame reads `layout left-half`.
- **No active window.** Close the Finder window, open a TextEdit window at 700 x 500, then make Finder the active app with no window. Open the launcher and run Right Half. The TextEdit window reads `layout right-half`.
- **Read back.** `scripts/window-frame.js` reads the Finder window frame through System Events and picks the screen the window overlaps most, as Ciel does. After Return it compares the frame with the visible area of the screen the window started on, within 3 points, so a window that lands on another display fails. It prints the `layout` the frame fills (`none` when it fills none) and whether it is `centered`, and the journey reads it again for up to 5 s until it prints the expected line. `window-commands.frame.txt` holds the frame before and after each command.
- **Proof.** `journey window-commands` saves `window-commands.frame.txt`, `window-commands.png` and `window-commands-shortcut.ax.txt`.

## Gotchas

- Without Accessibility access the command moves nothing: the launcher closes, Ciel Settings opens and Ciel asks for access. `doctor` fails first.
- Apps apply a frame late and can clamp it. Read the frame again until it matches or the time runs out, as the journey does.
- A new journey or test that sets up a target window also covers an active app with no window, as **No active window** does. #90 shipped a timeout toast over Discord because every earlier probe ran `activate` on its target first.
