<p align="center"><img src="assets/icon.png" width="112" alt="Ciel cloud painting icon"></p>

# Ciel

[![Checks](https://github.com/mauriciopolvora/ciel/actions/workflows/checks.yml/badge.svg)](https://github.com/mauriciopolvora/ciel/actions/workflows/checks.yml)

A small native macOS launcher for apps, files and window commands, with speech to text. Open it, type, and press Return.

Website: [cielmac.app](https://cielmac.app)

Ciel uses Swift and AppKit. It runs locally, with no account, server, or analytics. It makes three kinds of network request: the speech model and meaning search model downloads you start in Settings, and app updates. The interface stays black in both macOS light and dark appearance.

![Ciel opens as a blank black input box](assets/launcher-empty.png)

![Ciel search results](assets/launcher-search.png)

## Install

Download the signed and notarized app from [Releases](https://github.com/mauriciopolvora/ciel/releases/latest), or build it from source.

Requires an **Apple Silicon Mac** with **macOS 14 or later**. A source build also needs a **Swift 6 toolchain** (Apple's Command Line Tools are enough):

```sh
git clone https://github.com/mauriciopolvora/ciel.git
cd ciel
bash scripts/build.sh
bash scripts/install.sh
open ~/Applications/Ciel.app
```

Quit the installed Ciel from its menu bar menu before you install a new build. A local build has an ad-hoc signature, so macOS can ask for window access again after a rebuild. The [release guide](docs/releasing.md) covers Developer ID signing and notarization.

## Use

The default shortcut is **Control–Option–Space**. Change it in Settings.

| Key | Action |
| --- | --- |
| Type | Search apps, files and window commands |
| ↑ / ↓ | Select a result |
| Return | Run the selected result |
| ⌘1 … ⌘9 | Run one of the first nine results |
| Tab / Shift–Tab | Change search category |
| Escape | Close Ciel |
| ⌘, | Open Settings |

Search takes prefixes, abbreviations such as `vsc`, typing errors such as `safrai`, and words in any order. Drag the empty input, or its border once you have typed, to move Ciel. It snaps to guides at a quarter, half and three quarters of the display, and Option places it freely.

The cloud icon in the menu bar opens Settings, the Keyboard Guide, Window Shortcuts and Check for Updates. To hide it, turn off **Settings → Show menu bar icon**. Press **⌘,** in the launcher to open Settings again.

File search is off until you turn on Search files in Settings. Then, under All, Ciel also searches file names in your home folder through its own index on your Mac, and lists up to five files below the app results. Nothing leaves your Mac. Ciel does not use Spotlight. The index holds file names and folders only, never file contents. Desktop, Documents, Downloads and iCloud Drive need Full Disk Access, or folders that you choose.

Meaning search finds a file by what its name means, so `tax receipts` can find `invoice-2025-03.pdf`. Choose **Download** under By meaning in Settings, then turn it on. Ciel turns each file name and its two parent folders into numbers on your Mac with the EmbeddingGemma 2 model (309.9 MB). File contents are never read.

## Window commands

Window commands need Accessibility access: choose **Ciel Settings → Allow Access**, then turn on Ciel in macOS privacy settings. Commands include halves, quarters, three fourths, maximize, almost maximize, center, restore, minimize and moving between displays, each with an optional global shortcut. A command on a full screen window first takes it out of full screen. Moving windows between Spaces is not supported.

If macOS shows access as on but Ciel reports no access after a local rebuild, quit Ciel, remove its entry from Accessibility, add `~/Applications/Ciel.app` again, turn it on, and reopen Ciel.

## Speech to text

Turn on **Settings → Speech to text**, choose **Download** next to Speech model (550 MB), and set a dictation shortcut. Hold the shortcut and speak, or tap it to start and stop. Ciel pastes the text into the front app, or copies it without window access. The shortcut can be a single key: right Command, right Option or fn. A single key needs window access. To use fn, set **System Settings → Keyboard → Press 🌐 key to** to **Do Nothing**. The Parakeet Ultra model runs on your Mac with [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp).

## Privacy

Ciel makes three kinds of network request: the speech model download, the meaning search model download and app updates from Ciel's GitHub releases. A model downloads only when you choose **Download**, and Ciel checks its size and SHA-256. An update check sends only the Ciel and Sparkle versions. Dictated audio stays in memory on your Mac and is never saved or sent anywhere.

Preferences and your newest 500 launcher picks stay in the `app.mauriciopolvora.ciel` defaults domain. The app, file and meaning indexes stay in `~/Library/Caches/app.mauriciopolvora.ciel`, and turning a search off deletes its index. While Ciel is idle with Settings closed, its only recurring timer is Sparkle's daily update check, which stops when automatic checks are off.

## Development

Use macOS 14 or later, Swift 6 and [bun](https://bun.sh). Run `bun install`, then `bash scripts/check.sh`. Releases and site deploys: [releasing](docs/releasing.md).

## License

MIT. Speech uses [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) and the [Parakeet Ultra](https://huggingface.co/handy-computer/parakeet-ultra-gguf) model (CC BY 4.0). Meaning search uses [llama.cpp](https://github.com/ggml-org/llama.cpp) and the [EmbeddingGemma 2](https://huggingface.co/google/embeddinggemma-2) model (Apache 2.0 with the Gemma Prohibited Use Policy). `Resources/ThirdPartyNotices.txt` and the app bundle hold the licenses. See [artwork provenance](docs/artwork.md) for the icon source.
