# File search

Under All, a query of 2 or more characters also searches file names in Ciel's own index of the home folder. Ciel walks the folders once, keeps the index on disk and keeps it current with file system events. It never uses Spotlight. App and command rows show at once. Up to 5 file rows land below them, each with its folder in gray, and the selection stays where it was. While files are pending, a quiet `Searching files…` line shows below the rows. Return on a file row opens it with its default app.

## Sub-features
- `file-search-match` lists a file whose name has a word that starts with each typed word, with its folder (`~` for home).
- `file-search-open` opens the selected file with its default app with Return and closes the launcher.
- `file-search-scope` runs only under All, never under Apps or Windows or for 1 character. The index leaves out hidden folders, `~/Library` (except iCloud Drive with access), `node_modules` and other dependency folders, package contents and the exclusions set in the Files section of Settings. Desktop, Documents, Downloads and iCloud Drive need Full Disk Access, or a chosen folder inside them.
- `file-search-settings`: the Files section of Settings shows a red margin rule, a line in the voice face and Allow Access… while Desktop, Documents, Downloads or iCloud Drive is blocked, or while the Access row says Partly allowed or Not allowed, and a red dot on its sidebar row. Below it, the Search files part has the Search files switch, the large file count, a thin meter, one caption with the scope, the update and the last search time, and Rebuild Index, then a hairline and By meaning, with no box around them. Last searches follows, then the access mode, the folders and the exclusions as groups of rows. Last searches is a ledger with hairlines: each recent query with its By name and By meaning counts and times, and no bars. With the narrow sidebar each time sits under its count. A cell that is too narrow truncates and shows its whole text in its tooltip. A meaning pass that did not run reads off, skipped, indexing or stopped.
- `file-search-meaning`: the By meaning part of the Search files section has the Meaning search switch, an ⓘ tip, the file names ready for meaning search (31,420 of 48,210 file names ready), a meter, the size on disk, the power note and the model line: Download, Cancel or Remove. The switch turns on only when the model is ready. Before that a click springs it back and the Download button nudges. From the keyboard, or with motion off, it stays off and only the ring around Download shows. Remove turns meaning search off. With Search files off, the meaning switch reads off and dims, and it comes back on with Search files. The smoke check takes `settings-files-missing`, `settings-files-nudge`, `settings-files-ready` and `settings-files-off`. With scroll bars that always show, it also takes `settings-files-min` at the minimum size (480 by 400 pt) `settings-files-ledger-min` with Last searches scrolled into view at that size, and `settings-files-large` at 1200 by 900 pt (or the screen, if it is smaller), and fails if Settings would scroll sideways.
- `file-search-catch-up` finds a file written while Ciel was not running. After a relaunch, Ciel replays the file events it missed when the saved index matches, else it walks again. The log line `Ciel: file index replayed ...` or `Ciel: file index walked ...` says which.

## How to get to it (user POV)
- Open the launcher under All, type the start of a word in a file name, then press Return. Driven by **Find** and **Open**.
- Open Ciel Settings and click Files in the sidebar. Driven by **Sections** in [settings.md](./settings.md).
- Turn on Meaning search in the Files section. Not covered: it needs the EmbeddingGemma download over the network. The `--smoke-test` captures `settings-files-*` show its states.

## Driving it with ciel-verify.sh

Preconditions:
- The launcher is open after `launch`. `launch` turns on Search files, so Ciel walks the home folder at once.
- TextEdit is installed and is not running. In CI, Spotlight indexing is off (`sudo mdutil -a -i off`) and `CIEL_VERIFY_SPOTLIGHT_OFF=1` makes the journey fail unless `mdutil -s /System/Volumes/Data` says `Indexing disabled`.

- **First index.** The journey waits up to 180 s for the `Ciel: file index walked` (or `replayed`) line in `ciel.log` and prints it.
- **Fixture.** The journey writes `<word> notes.txt` and the decoy `<word> draft.txt` with a unique word in `~/Ciel Verify <run id>/` while Ciel runs. `ciel-verify.sh fixture file-search` does only this step and prints the word and the path.
- **Find.** Reopen the launcher and type `not` and the word without its last 2 characters. Run `ciel-verify.sh wait-for 'AXCell description="<word> notes\.txt, ~/Ciel Verify ' 15`. The tree lists the file row with its folder, and no row for the decoy.
- **Open.** Press Return. A new `TextEdit` process runs and the launcher closes. The journey checks the `AXDocument` of TextEdit's front window, then stops TextEdit by the pid it saved.
- **README.** The journey writes `~/Developer/ciel-verify-<id>/app/README` and 1500 `node_modules` READMEs beside it, types `readme`, and checks that the README row shows and no `node_modules` row does.
- **Relaunch.** The journey quits Ciel with a quit command (so it saves the index), writes `cielrelaunch<n>.txt`, starts Ciel again, prints the catch-up line from `ciel-relaunch.log`, and types the name to find the file.
- **Proof.** `journey file-search` saves `spotlight.txt`, `file-search.ax.txt`, `file-search.png`, `file-search.document.txt`, `file-search-readme.png` and `file-search-relaunch.png`.

## Gotchas
- File events reach Ciel about 0.5 s after a write, so a fixture row can take a second to show (the waits allow 15 s). A search during the first walk waits up to 10 s, then searches what the walk has so far.
- The journey keeps the fixture folder, as `window-commands` keeps its Finder folder. Delete old `~/Ciel Verify *` folders by hand.
- The `Searching files…` line comes and goes too fast to catch through System Events. `--smoke-test` captures it with a file source that holds its answer, in `.build/smoke/file-search-searching.png`.
