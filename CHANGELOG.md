# Changelog

All notable changes to Lean Memo are listed here, newest first. Each release's section is shown in the app
under **What's New** and is the text of its GitHub release.

## Unreleased

## 1.3.4 - 2026-12-18

- **Less work while idle.** To save battery, Lean Memo stops animating hidden recording controls and runs the audio meter only when you’re recording with the controls open. Low Power Mode also cuts back on animations.

## 1.3.3 - 2026-12-18

- **Browse, copy and save screenshots.** Click a meeting screenshot and use the arrow keys or swipe to browse. Right-click any image or use **Copy Image** (⌘C) or **Save As…** (⌘S). Quick Look is still in the screenshot’s menu.

## 1.3.2 - 2026-12-18

- **Copy Image** stays available when you right-click a meeting screenshot after moving left or right in Quick Look.

## 1.3.1 - 2026-12-11

- **Mute your mic from the floating recording controls.** Click the mic beside the timer to mute or unmute your voice in Lean Memo. A red slashed mic shows when you’re muted, and the other people’s audio keeps recording.

## 1.3.0 - 2026-12-09

- **Click a screenshot to see it large**: a picture on the Screenshots tab opens in Quick Look, where you can zoom, go full screen and step through the meeting's screenshots with the arrow keys.

## 1.2.0 - 2026-12-09

- **Take a screenshot from the recording indicator**: the camera on the indicator takes one right away, as the button in the menu-bar popover does.
- **Pause automatic screenshots** during a recording: click the camera with the clock on the recording indicator or in the menu-bar popover, and click it again to resume. It is struck through while they are paused, and the pause ends with the recording.

## 1.1.0 - 2026-12-09

- **Copy Notes** and **Copy Transcript**: a button on the Notes and Transcript tabs of a meeting copies what the tab shows. Pasted into Mail, Notes, Word or Teams it keeps its headings and lists; anywhere else it is plain text. The arrow next to the button copies it as Markdown.
- **Export as Plain Text…** saves the notes and the transcript as a text file, next to Export as Markdown… in a meeting's menu and the File menu.
- A recording now stops 10 seconds after its call ends instead of 30, and the menu-bar popover says **Call ended · stopping shortly** while it waits.
- In the menu-bar popover, a recording's row is highlighted under the pointer and shows that a click opens it in the Library. Open in Library is also in the row's menu.

## 1.0.0 - 2026-12-09

- **AI notes, screenshot descriptions and Ask**, off until you connect an AI in Settings → AI. Use your ChatGPT or Google subscription, an OpenAI API key, or any server that speaks the same protocol, such as Ollama or LM Studio on your Mac.
- **Use your ChatGPT or Google subscription** instead of an API key (Settings → AI → Use). Lean Memo starts OpenAI's Codex or Google's Antigravity command-line tool on your Mac, which you install and sign in to yourself; each request counts against your plan. Lean Memo never reads their sign-in, and disconnecting never signs them out. An API key is kept in the Keychain.
- The **Notes** tab of a meeting follows a full meeting template: a title, a summary, the participants, the topics, decisions, action items with an owner and a due date, open questions, and the companies and the place that were mentioned. Each point has a time that shows that place in the transcript and plays the audio from there.
- Notes are written by themselves after each transcript, and for an older recording when you click **Write Notes**. They say which model wrote them, they are part of the Markdown export, and a title you wrote yourself is never replaced.
- **Screenshot descriptions**: the AI describes each screenshot of a recording, with what it shows, its kind, and the people and companies on it. They are written by themselves after each screenshot when automatic notes are on, or by hand with Describe in the Library, and the notes use them.
- The **Screenshots** tab of a meeting shows each screenshot with its time, description and the text recognised on it. Open it, show it in Finder or copy its description from the card's menu.
- **Ask** answers a question about one meeting or all of them, from the transcripts and the screenshots, and shows the moments and the screenshots it rests on. Click one to see it and play the audio from there.
- **Search** also finds words in the text and the descriptions of screenshots, and the list says when a match is in a screenshot.
- Only the text of the transcripts involved, the screenshots of the recordings, the meetings' titles, dates and places, the people invited to them, and your question are sent, and only to the AI you connected, with your agreement. Audio is never sent. Keep a meeting from the AI in its menu in the Library. Settings → Privacy lists where it goes.
- **Automatic screenshots** (Settings → Recording, off by default): take one when a recording starts, every 2, 5 or 10 minutes, and when the screen changes a lot. They are silent, at least 20 seconds apart and at most 240 per recording. A camera symbol in the menu-bar popover and the recording indicator tells you they are on.
- **Place** (Settings → Recording, off by default): save where the Mac is when a recording starts and the name of the place, shown in the Library. macOS sends nearby Wi-Fi networks and the coordinates to Apple to find the place.
- **Calendar** (Settings → Meetings, off by default): a recording that starts at the time of a calendar event takes its title, place and the people invited, shown in the Library.
- Calls in **WhatsApp, Signal, Telegram, Discord and Viber** are now noticed and recorded like other meetings, and so are **iPhone calls** answered on the Mac. Each app can be switched off in Settings → Meetings.
- Settings → Privacy now shows the Location and Calendar permissions and the Apple Location Services connection.
- Storage now tells its two settings apart: **Deleted automatically** is the daily rule for audio, and **Clean up now** deletes older recordings once, by hand.
- Opening Settings, What's New or the welcome guide from the menu bar now closes the menu, so the window is not hidden behind it.
- The **Settings** window is wider, so every tab shows and none hides at the end of the toolbar.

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
