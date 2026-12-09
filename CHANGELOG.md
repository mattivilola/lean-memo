# Changelog

All notable changes to Lean Memo are listed here, newest first. Each release's section is shown in the app
under **What's New** and is the text of its GitHub release.

## Unreleased

- Storage now tells its two settings apart: **Deleted automatically** is the daily rule for audio, and **Clean up now** deletes older recordings once, by hand.

## 0.2.0 - 2026-12-09

- Audio can now be kept for 6 months or 1 year, next to 7, 30 and 90 days and forever.
- The Privacy pane now says exactly what each licence action sends: activating sends the licence key and this Mac's name, and Check Licence sends the licence key and the activation ID.
- A Settings pane that is taller than the screen now scrolls, so the end of the Privacy pane can be read on a small screen.
- **Keep audio for** is now set under Storage only; it is no longer repeated in the Recording pane.

## 0.1.0 - 2026-12-08

- Lean Memo lives in the menu bar and notices when a call starts in Zoom, Microsoft Teams, Slack, Webex, FaceTime or a browser, then offers to record it after a short countdown you can skip.
- Records your microphone and the other people's voices into one audio file per meeting. Recordings stay in a folder on your Mac that you choose.
- **Start Note** records anything else, such as a conversation in the room. Pause, resume and mute your microphone from the menu bar, the recording indicator or global shortcuts.
- The menu-bar popover lists today's recordings. Rename them, show them in Finder or delete them.
- A recording survives a crash or a change of audio device: the file stays playable and recording continues in the same file.
- **Transcripts** are written on your Mac by a speech model you download once (about 875 MB). Nothing is sent anywhere. Recordings wait their turn, and transcription pauses while you record and in Low Power Mode.
- The **Library** window lists every recording. Read the transcript with your side and the others' side told apart, play the audio in step with it, click a paragraph to play from there, change the speed, listen to one side only, and export the transcript as Markdown.
- **Search** in the Library finds a word in the titles and in everything that was said, as you type. It matches parts of words, so inflected forms are found too.
- **Screenshots** with the camera button or a shortcut: the picture is saved with the recording and the text in it is recognised on your Mac.
- **Storage** in Settings shows how much space recordings, transcripts and screenshots use, and cleans up older ones when you ask.
- A **welcome guide** at the first launch covers permissions, where recordings are kept, the speech model and the shortcuts. Open it again from Settings → General.
- Settings for the apps to watch, how long audio is kept (7, 30 or 90 days, or forever), a consent line to copy for the call, the shortcuts, opening at login and the recording indicator on screen.
- Settings → Privacy lists every network connection the app can make. There is no account, no analytics and no telemetry.
- The official build is activated with a licence key. Building from source needs none.
- Available in English, Finnish and Spanish.
- Automatic updates: the official build checks for a new version once a day and tells you in the menu-bar popover, and never restarts while you are recording. See what changed under **What's New**.
