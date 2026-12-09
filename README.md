# Lean Memo

A small, native macOS menu-bar app that remembers your meetings on your Mac.
It notices when a Teams, Meet or Zoom call starts, records both sides locally,
transcribes the recording on the device and makes it searchable. No account,
no cloud, no telemetry.

**Status: version 1.0.** The [changelog](CHANGELOG.md) lists what each release
brings.

## Principles

- **Local only.** Audio, transcripts, screenshots, notes and the search index
  stay on your Mac. Transcription runs on the device. What you record leaves
  the Mac only if you connect an AI, and then only as text and screenshots,
  never as audio.
- **Visible, never secret.** The menu-bar icon shows the recording state at all
  times, and a banner appears whenever a recording starts. There is no stealth
  mode.
- **Privacy defaults on.** Meetings only, exclusion lists, limited retention for
  raw audio, real deletion.
- **Lean.** Native Swift, small, fast, few permissions.
- **Your AI, your choice.** Recording, transcription and search need no AI
  service. Meeting notes, screenshot descriptions and questions are optional
  and use a model you connect yourself: your ChatGPT or Google subscription, an
  API key, or a model running on your Mac.
- **You own it.** Recordings, transcripts and notes are ordinary files in a
  folder you choose. Protect them the way you protect your other files, for
  example with FileVault.

## Requirements

macOS 26 or later on Apple silicon.

## Source and official builds

The source is published so that anyone can check what the app does and build it
for themselves. Signed, notarized builds with automatic updates and support are
available at [leanmemo.com](https://leanmemo.com).

To build it yourself, see [docs/BUILDING.md](docs/BUILDING.md).

## Licence

Copyright © 2026 ILO Applications S.L.

Lean Memo is free software under the
[GNU Affero General Public License, version 3 or later](LICENSE).
The name, logo and icon are covered by the [trademark policy](TRADEMARKS.md).
See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).
