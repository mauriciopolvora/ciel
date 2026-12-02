<p align="center"><img src="assets/icon.png" width="112" alt="Ciel cloud painting icon"></p>

# Ciel

[![Checks](https://github.com/mauriciopolvora/ciel/actions/workflows/checks.yml/badge.svg)](https://github.com/mauriciopolvora/ciel/actions/workflows/checks.yml)

A small native macOS launcher for apps and window commands. Open it, type, and press Return.

Website: [cielmac.app](https://cielmac.app)

Ciel uses Swift and AppKit. It runs locally, with no account, server, or analytics. It makes three kinds of network request: the speech model and meaning search model downloads you start in Settings, and app updates. The interface stays black in both macOS light and dark appearance. Its icon is an original Monet-inspired cloud painting.

![Ciel opens as a blank black input box](assets/launcher-empty.png)

Results appear after you type. Clearing the input returns to the empty box.

![Ciel search results](assets/launcher-search.png)

## Build and install

Download the signed and notarized app from [Releases](https://github.com/mauriciopolvora/ciel/releases/latest), or build it from source.

Requires an **Apple Silicon Mac** with **macOS 14 or later** and a **Swift 6 toolchain**. Apple's Command Line Tools are sufficient for local builds. Full Xcode is optional.

```sh
git clone https://github.com/mauriciopolvora/ciel.git
cd ciel
bash scripts/build.sh
bash scripts/install.sh
open ~/Applications/Ciel.app
```

The scripts create `dist/Ciel.app` and install it in `~/Applications`. Quit the installed launcher before an update. If its menu bar icon is hidden, use Activity Monitor to quit it. Installation saves the previous app under `.build/backups`.

Local builds use an ad-hoc signature. They are not notarized public releases. macOS window access may need approval again after a rebuild. See the [release guide](docs/releasing.md) for Developer ID signing, notarization, and distribution.

## Use

The default shortcut is **Control–Option–Space**. Existing users keep their saved shortcut. Change it in Settings.

| Key | Action |
| --- | --- |
| Type | Search apps and window commands |
| ↑ / ↓ | Select a result |
| Return | Run the selected result |
| ⌘1 … ⌘9 | Run one of the first nine results |
| Tab / Shift–Tab | Change search category |
| Escape | Close Ciel |
| ⌘, | Open Settings |

The launcher opens with a focused, empty input. It has no placeholder, symbols, or suggestions. Results and the category button appear only after you type. Hold Command to reveal result shortcuts. Click the category button to switch between All, Apps, and Windows. The empty launcher is 68 points tall. It expands to fit search results. App icons and window outlines identify each result.

Search supports prefixes, abbreviations such as `vsc`, typing errors such as `safrai`, accents, and multiple words in any order. Exact matches take priority over usage history. Successful app launches and window commands update local ranking for future searches. The empty launcher stays blank. File search is off until you turn on Search files in Settings. Then, under All, Ciel also searches file names in your home folder through its own index on your Mac, and lists up to five files below the app results. Nothing leaves your Mac. Ciel does not use Spotlight, so file search works when Spotlight indexing is off. The index holds file names and folders only, never file contents, and Ciel keeps it current with file system events. It leaves out hidden folders, `~/Library`, `node_modules` and other dependency folders. The Files section in Settings sets the folders, the exclusions and the access, and shows a red banner with **Allow Access…** while a folder is blocked or access is missing: with Full Disk Access, Ciel also lists Desktop, Documents, Downloads and iCloud Drive. Without it, choose folders, and Ciel lists only those. Return opens a file with its default app. Meaning search is off until you choose **Download** under By meaning in the Search files card of the Files section in Settings, then turn it on. It finds a file by what its name means, so `tax receipts` can find `invoice-2025-03.pdf` in `Documents/Taxes`. When a search has fewer than five name matches, Ciel fills the free rows with the closest files by meaning. Ciel turns each file name and its two parent folders into numbers on your Mac with the EmbeddingGemma 2 model. On the power adapter it reads 16 names at a time without a rest. On battery it reads 8 at a time and rests three times as long as each batch took, at least 2 seconds. It pauses in Low Power Mode and while the Mac is hot, and goes on from where it stopped. A search never waits for more than the batch in flight. The model loads when you open the launcher and unloads after 2 minutes without use, so it holds no memory while Ciel sits idle. File contents are never read. The model is a 295.5 MB download, checked against a pinned size and SHA-256, and runs on [llama.cpp](https://github.com/ggml-org/llama.cpp).

Drag the empty input, or the border around a populated search, to move Ciel. White guides divide the usable display at one-quarter, one-half, and three-quarters. Nearby guides brighten. Release within 24 points to snap the input center to a guide. Hold Option to place it freely. Guides disappear when you release the mouse. Ciel remembers each display’s position across reopening and restart.

The cloud icon in the menu bar provides Settings, Keyboard Guide, Window Shortcuts, Rescan Applications, About, Check for Updates, License Notices, and Quit. Launch at login is optional in Settings.

To hide the cloud icon, turn off **Settings → Show menu bar icon**. This takes effect immediately and stays off after restart. Open the launcher and press **Command–Comma** to return to Settings and show the icon again. You can also open Ciel from Applications if the launcher shortcut is unavailable.

![Ciel settings](assets/settings-dark.png)

## Window commands

App search works without Accessibility access. Window commands require it. Choose **Ciel Settings → Allow Access**, then enable the installed Ciel app in macOS privacy settings. Focus the window you want to change, then open Ciel. Ciel retains that target window.

Commands include halves, quarters, three fourths, maximize, almost maximize, center, restore, minimize, and moving between displays. Set optional global shortcuts in the Shortcuts section of Settings, which **Window Shortcuts…** in the menu bar icon's menu also opens. Press Escape to cancel recording. Press Delete to clear a window shortcut. Conflicts leave the previous shortcut in place.

Center Three Fourths uses 75% of the usable width, with equal left and right margins.

Maximize fills the usable screen. It does not enter macOS full screen. A command on a full screen window first takes it out of full screen, then applies to the screen it returns to. Almost Maximize uses 90% of the usable width and height. Center preserves size unless the window exceeds the screen. Restore swaps the last two window bounds. Moving between displays preserves relative position and size. Displays are ordered left to right, then top to bottom.

Some apps enforce minimum sizes or reject resizing. Ciel reports these limits. Moving windows between Spaces is not supported.

If macOS shows access enabled but Ciel reports no access after a local rebuild, quit Ciel, remove the old launcher entry from Accessibility (Device Control and Data Access on newer macOS), add `~/Applications/Ciel.app`, enable it, and reopen Ciel. A stable Developer ID certificate avoids the ad-hoc identity change.

## Speech to text

Ciel turns speech into text on your Mac with the Parakeet Ultra model. Turn on **Settings → Speech to text**, choose **Download** next to Speech model, and set a dictation shortcut. Hold the shortcut, speak, and release, or tap it once to start and again to stop. Two small pills at the bottom of the screen show your voice and the words Ciel hears: a waveform that follows the microphone level, and above it the live transcript. Ciel transcribes as you speak, so the text pastes into the front app soon after you stop. Without window access, it copies the text to the clipboard instead. macOS asks for microphone access the first time you dictate.

The dictation shortcut can be a single key: right Command, right Option or fn. Press it alone while recording the shortcut. A single key needs window access, and it never starts dictation as part of another shortcut, such as right Command and C. To use fn, set **System Settings → Keyboard → Press 🌐 key to** to **Do Nothing**.

The model is a 550 MB download. Ciel checks its size and SHA-256 against pinned values before using it, and resumes an interrupted download. It is stored in `~/Library/Application Support/app.mauriciopolvora.ciel/Models`. **Remove** deletes it. Speech runs on [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) with Metal.

## Privacy and resource use

Preferences and launch history are stored in the `app.mauriciopolvora.ciel` defaults domain. Launch history includes your newest 500 picks: the text you typed and the result you chose. The app catalog is cached at `~/Library/Caches/app.mauriciopolvora.ciel/apps.json`. When Search files is on, the file name index is stored at `~/Library/Caches/app.mauriciopolvora.ciel/files.index`. Turning Search files off deletes it. When Meaning search is on, its index of file name meanings is stored at `~/Library/Caches/app.mauriciopolvora.ciel/meaning.index`. Turning Meaning search off deletes it. **Remove** deletes the model.

Ciel makes three kinds of network request: the speech model download, the meaning search model download and app updates. Each model download starts only when you choose **Download** in Settings. App updates are checks and downloads from Ciel's GitHub releases. A check fetches the appcast about once a day and sends only the Ciel and Sparkle versions. An update downloads when you choose to install it, or without asking after you turn on automatic installs. Turn automatic checks off with **Settings → Automatically check for updates**, or check by hand with **Check for Updates…** in the menu bar. Dictated audio stays in memory on your Mac and is never saved or sent anywhere.

Ciel has one resident process. It scans standard application folders and nested app folders up to five levels deep. Recursive filesystem events trigger background updates after app changes. Wake and volume changes also refresh the catalog. An unchanged scan does not rewrite the cache or rebuild launcher rows. Bundle changes invalidate affected icons. Icon retrieval and drawing run outside the main actor, with bounded work and cache limits. Window commands run on a serial background executor. With Search files on, Ciel walks the chosen folders once at low priority, then updates the index from file system events and saves it a few seconds after a change. With Meaning search on, Ciel reads new file names into its meaning index at low priority, with smaller batches and rests on battery, and not at all in Low Power Mode or while the Mac is hot. A one-time timer unloads its model after 2 minutes without use. While Ciel is idle with Settings closed, its only recurring timer is Sparkle's daily update check, which stops when automatic checks are off.

Search and keyboard selection do not wait for animation. Pointer hover uses a 120 ms transition. Reduce Motion and the animation setting disable motion. Reduce Transparency uses an opaque surface. Increase Contrast strengthens boundaries. Ciel uses native text editing and accessibility labels.

## Development

```sh
bash scripts/check.sh
```

Native UI checks open temporary windows. They run only under a separate bundle identifier, so they keep your Ciel preferences unchanged. Unit tests need no Accessibility access. Run `bash scripts/check.sh --unit-only` for checks that do not open windows. The window check moves only its own temporary test windows. It needs Accessibility access for the app that runs `check.sh`, such as your terminal. Without access it is skipped locally, and CI fails.

- `Sources/Ciel`: the testable CielApp library, one folder per feature: `App` (startup, preferences, design tokens, updates), `Launcher` (panel, results, app catalog, icons), `Windows`, `Dictation`, `Shortcuts` (hotkeys and Spotlight shortcuts), `Settings`, `Onboarding`, and `Diagnostics` (explicit native launcher, catalog, and window checks).
- `Sources/CielMain`: the app executable entry point.
- `Sources/CielCore`: search, the meaning index, usage history, app discovery, window geometry, and speech model state.
- `Sources/CielBenchmarks`: release search benchmarks with JSON reports and configurable budgets.
- `Tests/CielCoreTests`: discovered Swift Testing tests for core behavior.
- `Tests/CielAppTests`: app tests, in the same feature folders as `Sources/Ciel`, and shared test helpers in `Support`.
- `Resources`: app metadata, artwork, and dependency notices.
- `assets`: images for the README and the design system.
- `scripts`: build, install, checks, and notarized release packaging.
- `site`: the [cielmac.app](https://cielmac.app) landing page, a static Cloudflare Worker. Deploy it with `cd site && bun install --frozen-lockfile && bun run deploy`. The deploy also needs Node.js 22.23 or later on the `PATH`, because wrangler loads its config with Node.

Format Swift files with `swift format format --in-place --recursive Sources Tests scripts/GenerateIcon.swift scripts/release/GenerateDMGBackground.swift scripts/release/VerifyUpdate.swift Package.swift`. The local check script and GitHub CI enforce the shared `.swift-format` settings.

`bash scripts/coverage.sh` runs the unit tests with code coverage. It writes a summary table to `.build/coverage/summary.md` and an HTML report to `.build/coverage/html`. The CI `coverage` job shows the table in its run summary and keeps the report as the `Ciel-coverage` artifact.

Swift 6 checks actor ownership and values that cross worker boundaries. Search and native performance reports are saved under `.build/performance`. Compare search speed with a passing report from the same Mac and toolchain, saved apart from the current output: `bash scripts/benchmark.sh --baseline .build/performance/previous-search-engine.json`. `bash scripts/benchmark.sh --help` lists the other options.

See [contributing](CONTRIBUTING.md) and [design system](docs/design-system.md).

## License

MIT. Speech uses [transcribe.cpp 0.4.1](https://github.com/handy-computer/transcribe.cpp) and the bundled ggml, miniz, and Silero VAD code, all under MIT-style licenses. The [Parakeet Ultra](https://huggingface.co/handy-computer/parakeet-ultra-gguf) model is by Moondream, post-trained from NVIDIA parakeet-tdt-0.6b-v3, and licensed under CC BY 4.0. Meaning search uses [llama.cpp b12897](https://github.com/ggml-org/llama.cpp) under the MIT license and the [EmbeddingGemma 2](https://huggingface.co/google/embeddinggemma-2) model by Google DeepMind, licensed under Apache 2.0 with the Gemma Prohibited Use Policy. These licenses are included in `Resources/ThirdPartyNotices.txt` and the app bundle. See [artwork provenance](docs/artwork.md) for the icon source.
