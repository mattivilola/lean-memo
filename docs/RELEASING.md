# Releasing Lean Memo

One command stages a signed, notarized release, and one command publishes it to GitHub Releases. Installed
official builds then update themselves, and every release carries release notes that people see in the app.

`make release` builds the official app, signs it, has Apple notarize and staple it, puts it in a DMG, notarizes
and staples that too, and generates the signed Sparkle appcast. `make publish` uploads the three files to a GitHub
draft, downloads them again to compare their SHA-256 digests, and only then publishes. Nothing is published
until every uploaded file has been verified.

## One-time setup

Use a Mac with the Xcode command line tools, Python 3.10 or newer, and the GitHub CLI logged in with access to
`mattivilola/lean-memo`. The Developer ID certificate and the Apple notary credentials must be in the Keychain.
The project defaults to the identity `Developer ID Application: Matti Vilola (MM233FKU38)` and the notary profile
`lean-memo`. Create the profile once, with an app-specific password from account.apple.com:

```sh
xcrun notarytool store-credentials lean-memo --apple-id 'you@example.com' --team-id MM233FKU38
```

Sparkle verifies updates with an EdDSA key pair. The private key stays in your login Keychain under the account
`LeanMemo`; the public key is committed as `release/sparkle-public-key.txt`. Create them once, with the tools of the
pinned Sparkle package (they exist after `swift package resolve`):

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account LeanMemo
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account LeanMemo -p > release/sparkle-public-key.txt
```

Back the private key up in a password manager, and delete the exported file afterwards. If the key is lost,
no installed app can be updated again.

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account LeanMemo -x sparkle-private-key.txt
```

Never commit or upload the private key. The first time `make release` signs an appcast, macOS asks whether
`generate_appcast` and `sign_update` may use the key in your Keychain: choose Always Allow. The question comes up
again when the tools are at a new path, for example in a new checkout. Then check every prerequisite:

```sh
make doctor
```

`make doctor` reports each prerequisite on its own line (tools, signing identity, notary profile, GitHub login,
public key file, Keychain key) and, when the key is missing, prints the commands above.

## Every release

Every release gets a new version and a summary of what changed for people. Patch and minor bumps are the default;
a major bump only when the owner asks for it.

1. Write the changes for users, not commit titles, as bullet points under `## Unreleased` in `CHANGELOG.md`.
2. Start the release: `make bump PART=patch` (or `minor`; a major bump is `make bump PART=major MAJOR=yes`).
   This turns `Unreleased` into `## X.Y.Z - date`, adds a fresh empty `Unreleased` and writes `VERSION`. It refuses
   when `Unreleased` is empty. It does not commit.
3. Review, commit and push `VERSION`, `CHANGELOG.md` and the code. The release scripts bind staging, the `vX.Y.Z`
   tag and the GitHub release to that exact commit, and require a clean working tree.
4. Check and stage:

   ```sh
   make test
   make doctor
   make release
   ```

5. Publish:

   ```sh
   make publish
   ```

The first release is the version already in `VERSION`: instead of `make bump`, turn `## Unreleased` into
`## 0.1.0 - <date>` by hand and add an empty `## Unreleased` above it. The download and update links work for other
people only once the repository is public, which happens when the first version is published.

### What `make release` does

It refuses to run without release notes for `VERSION` in `CHANGELOG.md`, a clean tree, a pushed commit, the key
files and every credential. Then, in this order and resumable after any failure:

1. Builds the official app (`LEANMEMO_OFFICIAL_BUILD=1`, the same switch as `make build OFFICIAL=1`) and copies it
   to `dist/releases/vX.Y.Z/`. The commit's SHA is embedded in `Info.plist` and checked.
2. Signs inside out with the hardened runtime and a secure timestamp: every Mach-O and nested bundle the app
   contains (Sparkle's XPC services, `Autoupdate`, `Updater.app`, the framework, and any helper executable in
   `Contents/MacOS` or `Contents/Helpers`), then the app with `script/LeanMemo.entitlements`.
3. Submits the app to Apple's notary service with the Keychain profile, waits, and staples the ticket.
4. Builds `Lean-Memo.dmg` (compressed, volume "Lean Memo", with the app and an `Applications` link) from the stapled
   app, signs it, notarizes it, staples it.
5. Checks both with `spctl`, mounts the DMG to check its contents, and generates the Sparkle appcast over the DMG with
   this version's release notes, then verifies the appcast and DMG signatures.

The three outgoing files are in `dist/releases/vX.Y.Z/`, with `release-state.json` and the notary receipts:

- `Lean-Memo.dmg`
- `appcast.xml`
- `Lean-Memo.dmg.sha256`

A failed or still running notarization keeps its receipts there, and rerunning `make release` resumes the same
submission instead of starting another. A staged version bound to a different commit is refused.

### What `make publish` does

It verifies the staged files again, then creates or resumes only the draft for the `vX.Y.Z` tag at the exact source
commit, uploads the three files, downloads each one back and compares size and SHA-256, and marks the release
published and latest. A published version is never replaced, a version older than the latest release is refused,
and unexpected assets in the draft stop the command. The GitHub release text is the version's section of
`CHANGELOG.md`.

The website's download link is the stable name of the latest DMG:

```text
https://github.com/mattivilola/lean-memo/releases/latest/download/Lean-Memo.dmg
```

The apps read the appcast from the stable feed address, which resolves to the latest release's `appcast.xml`:

```text
https://github.com/mattivilola/lean-memo/releases/latest/download/appcast.xml
```

Do not edit a generated appcast after it has been signed. Regenerate it with `make release`.

## What people see

- Official builds check once a day and download in the background, as Sparkle's automatic updates do. A found update
  does not open a window: the menu-bar popover shows "Lean Memo X is available" with **Update…**, and the status
  item's accessibility value says so. **Update…** and **Check for Updates…** open Sparkle's update window with
  the release notes.
- An update never installs or relaunches the app while a recording is under way. It proceeds when the recording
  ends, and quitting the app finishes the recording first as always.
- After an update, **What's New** opens once, and is always available under Settings → About.
- A community build (made from source) has no updater, and its Check for Updates items are disabled.

## DMG background

`branding/approved/distribution/dmg-background.png` is not used: laying out a DMG window needs either a script that
drives Finder or a hand-written `.DS_Store`. The DMG is therefore plain: the app and the `Applications` link.

## Installing the staged app

```sh
make install
```

installs the staged, notarized app at `/Applications/Lean Memo.app` after checking its signature. It refuses while
Lean Memo is running (it never quits or replaces a running app, so a recording is never interrupted), checks the
bundle identifier of what it replaces, and keeps the previous app as a timestamped backup. If `/Applications` is not
writable it asks macOS for administrator authorization for the copy only.

## Overrides

Make reads the version from the tracked `VERSION` file; passing a different `VERSION` is rejected so bundle
metadata, release tag and asset URLs stay in sync. To use another Developer ID identity, Keychain profile or
Sparkle account (they name Keychain items and are not secrets):

```sh
make doctor CODESIGN_IDENTITY='Developer ID Application: Name (TEAMID)' \
  NOTARY_KEYCHAIN_PROFILE='profile-name' SPARKLE_KEYCHAIN_ACCOUNT='LeanMemo'
```

Do not add CI secret storage or commit private signing or notary material: releases are made on a Mac you control.
