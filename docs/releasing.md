# Release Ciel

## Release from GitHub

`.github/workflows/release.yml` publishes a release on a macOS runner. No Mac is needed.

1. Bump `CFBundleShortVersionString` in `Resources/Info.plist` and merge. Leave `CFBundleVersion` as it is: `scripts/build.sh` writes the UTC commit time of `HEAD` as the build number. Sparkle offers only a higher build, so when the release check refuses the build number (two commits in one minute, or a rebased commit with an older time), release from a later commit.
2. Wait for the `push` run of `Check Ciel` to pass on the head of `main`. A manual run does not count.
3. Run `gh workflow run release.yml --ref main -f version=<version>`. It releases the head of `main` and tags it `v<version>`.

To test signing and notarization without a release, add `-f dry_run=true` with the current version. A dry run stops before the tag and the release.

The job runs in the `release` environment. Only runs from `main` can use it, and admins cannot bypass this rule. Only that environment holds these secrets:

| Secret | Use |
| --- | --- |
| `CIEL_DEVID_P12_BASE64` | Developer ID Application certificate and private key, as a base64 `.p12` |
| `CIEL_DEVID_P12_PASSWORD` | Password of that `.p12` |
| `CIEL_NOTARY_APPLE_ID` | Apple ID for `notarytool` |
| `CIEL_NOTARY_PASSWORD` | App-specific password of that Apple ID |
| `CIEL_NOTARY_TEAM_ID` | Team ID for `notarytool` |
| `CIEL_SPARKLE_ENV` | Contents of `ciel-sparkle.env`, the line `SPARKLE_PRIVATE_ED_KEY=<key>` |

The workflow in `.github/workflows/checks.yml` checks each pull request and each push to main. It builds an ad-hoc signed app and uploads it as a development archive. It also builds and checks a development disk image with `scripts/release/dmg.sh`, opens it in Finder and uploads a screenshot of the window as `Ciel-disk-image-window`. It does not publish anything.

A pull request run or a push run to main skips a macOS job that already passed on the same input files, for example when the change is only in the site or the docs, and its summary links the run that passed. `scripts/job-inputs.sh` lists the input files of each job. Before a job runs, it deletes every other tracked file, so a job that reads a file outside its list fails. When that happens, add the file to the list.

A push run to main also reuses the results of the pull request that was merged, so a merge normally runs no macOS job on `main`. `scripts/merged-pass.sh` does this only when one pull request of this repo made the commit, its head has the same tree as the commit and has the commit before the merge, its base was always `main`, its branch had no other pull request, and the newest result of each macOS job on that head is a pass. In any other case, the push run reuses only a pass that `main` already has, and the log of the `passed` job says why. A release needs a passed push run, and that run can rest on the results of the pull request.

After a merge that changes the speech model, the meaning model, the Swift version of the runner or the package files of `scripts/lint/wrappers`, run `gh workflow run checks.yml --ref main` once. A run on `main` that skips `check` and `app` caches neither the new model nor the new build of the wrappers lint, so each pull request would download the model and build the lint again.

When each macOS job has a result on the head, an edit of the title or the body of a pull request runs none of them. It takes the newest result of each job, so a failed job still fails `gate`, and a push runs them again. When no run finished a job on the head, the run of the edit checks the head as a push does. This happens when the edit comes while the run of a push is still pending, because it replaces that run.

A run that skips a job uploads no artifact for it, so get the artifacts from the linked run. Artifacts last 14 days, and a reused pass can be older. A manual run (`gh workflow run checks.yml --ref <branch>`) reuses no pass, so use it to run each job in full and get new artifacts.

### Roll back

A published release is live as soon as the workflow uploads it, even when the check after it fails. To stop new downloads and updates of a bad release, do one of these:

- `gh release edit v<previous> --latest` points the download link and the appcast back to the previous release. Releases before 0.6.0 have no appcast, so after a rollback to one of them installed copies find no update. Releases up to and including 0.6.0 have no `Ciel.dmg`, so after a rollback to one of them the site download buttons return 404 until you point `site/public/index.html` at `Ciel.zip` and deploy the site.
- `gh release delete v<bad> --cleanup-tag` removes the release and its tag, so the workflow can release that version again.
- `gh release delete-asset v<version> <delta file>` is the smallest fix when only one delta is bad. The copies that ask for it then download the full archive.

Sparkle never offers a lower or equal build, so copies that already updated stay on the bad build. To fix them, release a new version from a newer commit. A deleted release is not in the build number check, so after `gh release delete`, release from a commit whose build number is higher than the build of the deleted release.

## Sign and notarize on a Mac

Install a **Developer ID Application** certificate and its private key in the keychain, and create a `notarytool` keychain profile, or set `NOTARY_APPLE_ID`, `NOTARY_PASSWORD` and `NOTARY_TEAM_ID`. Copy `~/.config/secrets/ciel-sparkle.env` from mauriciovps to the same path, with mode 600, or set `SPARKLE_KEY_FILE`. Keep credentials, certificates and the key out of the repository. The only copy of the key in GitHub is the `CIEL_SPARKLE_ENV` secret.

```sh
SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
NOTARY_PROFILE='ciel-notary' \
bash scripts/release.sh
```

The script publishes nothing. It prints the `gh release create` command that uploads the files. Review the signed app before you run it.

To change the disk image window, edit the geometry at the top of `scripts/release/dmg.sh`, run `bash scripts/release/dmg.sh --layout` on a Mac that holds no release secrets, build an image, look at its window in Finder, and commit `Resources/DiskImage.DS_Store`.

## Update deltas

An installed copy downloads a Sparkle delta instead of the whole app when the appcast has one for its build. A release makes a delta from each of the 3 newest earlier releases, and copies of older releases download the full archive. A copy also gets the full archive when its delta does not download or does not apply.

- An earlier zip counts only when its signature in the `appcast.xml` of its release matches `SUPublicEDKey`. `scripts/release/previous-releases.sh` checks it before the job reads a secret, and `scripts/release/deltas.sh` checks it again before it opens the zip. A change of `SUPublicEDKey` leaves out the deltas from every release that the old key signed.
- A problem with one delta leaves out that delta, and the release goes on: an earlier zip that does not download or has no valid signature, an error of `BinaryDelta`, or a delta that is not smaller than the full archive. The log has a line that starts with `No delta from`, `No zip in` or `Could not list the releases`. A delta that does not rebuild the new app exactly is also left out, and the run shows a warning that names the earlier version.
- The release fails before anything is published when the appcast has a wrong length or signature, lists a delta that is missing, or does not list a delta that would be uploaded.
- The deltas use format 4, which needs Sparkle 2.7 or later in the old copy. Every release since 0.6.0 has it. Before you raise the format in `scripts/release/deltas.sh`, check the Sparkle version of the 3 releases that the deltas start from.
- `scripts/release/prove-deltas.sh` tests all of this on small apps with a key that it makes. The release job runs it before it reads a secret. After a change to these scripts, run it on a Mac.

On a Mac, run `bash scripts/release/previous-releases.sh <version> dist/previous Resources/Info.plist` before `scripts/release.sh`. Without it, the release has only the full archive.

## Check the release

1. Run `bash scripts/check.sh` with other launcher copies closed. It skips the window check without Accessibility access, so also confirm that CI passed on the release commit.
2. Install the exact signed bundle in Applications and open it through Finder.
3. Check global shortcut, app launch, settings, category control, and window commands in everyday apps. Download the speech model, grant microphone access, and dictate into a text field.
4. Check login behavior after logout or reboot. Check light and dark appearance and macOS accessibility display settings.
5. Download the release on a clean Mac. Verify Gatekeeper acceptance and the checksum.
6. Check macOS 14 runtime behavior on an Apple Silicon Mac.

## Deploy the site

Run `cd site && bun install --frozen-lockfile && bun run deploy`. Wrangler loads its config with Node, so it needs Node.js 22.23 or later on the `PATH`.

## Upgrade identity

Saved shortcuts and launch history belong to the bundle identifier `app.mauriciopolvora.ciel`, so keep it, and sign each public update with the same Developer ID certificate. An ad-hoc signature changes when the code changes, so after a local rebuild re-authorize window access for the installed Ciel. `scripts/install.sh` saves the old bundle under `.build/backups`: to roll back, quit Ciel and copy it back to `~/Applications`.

## What's New and release notes

After an update, Ciel shows What's New once when `Resources/WhatsNew/whats-new.json` has an entry for the running version. The release notes come from the same entry, so write it before you release, and keep no separate changelog. The videos come from the `Ciel-whats-new-videos` artifact of a `Check Ciel` run. When the `app` job of that run reused a pass, the artifact is in the run that its summary links. A video names its `file` and a `label` that says what the clip shows.

Ciel 0.5.0 and older have no updater. People who installed those versions must download Ciel once by hand.
