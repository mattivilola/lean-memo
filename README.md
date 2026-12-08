# Lean Memo

A small, native macOS menu-bar app that remembers your meetings on your Mac.
It notices when a Teams, Meet or Zoom call starts, records both sides locally,
transcribes the recording on the device and makes it searchable. No account,
no cloud, no telemetry.

**Status: early development.** There is no release yet, and nothing here is
ready for daily use.

## Principles

- **Local only.** Audio, transcripts, screenshots, notes and the search index
  stay on your Mac. Transcription runs on the device.
- **Visible, never secret.** The menu-bar icon shows the recording state at all
  times, and a banner appears whenever a recording starts. There is no stealth
  mode.
- **Privacy defaults on.** Meetings only, exclusion lists, limited retention for
  raw audio, real deletion.
- **Lean.** Native Swift, small, fast, few permissions.
- **Your AI, your choice.** Recording, transcription and search need no AI
  service. Meeting notes and questions are optional and use a model you connect
  yourself.
- **You own it.** Recordings, transcripts and notes are ordinary files in a
  folder you choose. Protect them the way you protect your other files, for
  example with FileVault.

## Requirements

macOS 26 or later on Apple silicon.

## Source and official builds

The source is published so that anyone can check what the app does and build it
for themselves. Signed, notarized builds with automatic updates and support will
be sold at [leanmemo.com](https://leanmemo.com).

To build it yourself, see [docs/BUILDING.md](docs/BUILDING.md).

## Licence

Copyright © 2026 ILO Applications S.L.

Lean Memo is free software under the
[GNU Affero General Public License, version 3 or later](LICENSE).
The name, logo and icon are covered by the [trademark policy](TRADEMARKS.md).
See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).
