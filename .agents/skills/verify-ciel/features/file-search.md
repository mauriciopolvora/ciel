# File search

Under All, a query of 2 or more characters also searches file names in the home folder through the Spotlight index. App and command rows show at once. Up to 5 file rows land below them, each with its folder in gray, and the selection stays where it was. While files are pending, a quiet `Searching files…` line shows below the rows. Return on a file row opens it with its default app.

## Sub-features

- `file-search-match` lists a file whose name has a word that starts with each typed word, with its folder (`~` for home).
- `file-search-open` opens the selected file with its default app with Return and closes the launcher.
- `file-search-scope` runs only under All, never under Apps or Windows or for 1 character. Spotlight searches only the visible folders of home, so files directly in `~`, hidden folders and `~/Library` (iCloud Drive too) are left out. `node_modules` and package contents are left out after the query.

## How to get to it (user POV)

- Open the launcher under All and type the start of a word in a file name, then press Return.

## Driving it with ciel-verify.sh

Preconditions:

- The launcher is open after `launch`, and Spotlight indexing is on for the home folder (`mdutil -s "$HOME"`).
- TextEdit is installed and is not running. The journey fails when it still runs after the Spotlight wait, because then Return proves nothing.

- **Fixture.** The journey writes `<word> notes.txt` and the decoy `<word> draft.txt` with a unique word in `~/Documents/Ciel Verify <run id>/`, then waits up to 150 s for `mdfind -onlyin <folder> -name <word>` to list both. `ciel-verify.sh fixture file-search` does only this step and prints the word and the path.
- **Find.** Reopen the launcher and type `not` and the word without its last 2 characters, so the query has 2 words and each is the start of a word. Run `ciel-verify.sh type "not <prefix>"`, then `ciel-verify.sh wait-for 'AXCell description="<word> notes\.txt, ~/Documents/Ciel Verify ' 15`. The tree lists the file row with its folder, and no row for the decoy, which has no word that starts with `not`.
- **Open.** Press Return. A new `TextEdit` process runs and the launcher closes. The journey reads the `AXDocument` of TextEdit's front window and checks that it is the fixture file, then stops TextEdit by the pid it saved.
- **Proof.** `journey file-search` saves `file-search.ax.txt`, `file-search.png` (cropped to the launcher window) and `file-search.document.txt`.

## Gotchas

- The first Spotlight query after a while can take 0.1 to 2 s. That is when `Searching files…` shows, and a wait for `No matches` must allow for it.
- A new file reaches the Spotlight index late, so the fixture wait is 150 s. When indexing is off, the fixture step fails and names `mdutil`.
- The journey keeps the fixture folder, as `window-commands` keeps its Finder folder. Delete old `~/Documents/Ciel Verify *` folders by hand.
- The `Searching files…` line comes and goes too fast to catch through System Events. `--smoke-test` captures it with a file source that holds its answer, in `.build/smoke/file-search-searching.png`.
