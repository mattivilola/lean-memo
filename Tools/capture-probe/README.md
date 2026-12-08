# capture-probe

Diagnostic command line tool for checking what Lean Memo sees and records on a Mac. It is a thin wrapper around
the `LeanMemoCapture` library of the main package, so it exercises the same code the app uses. It is not shipped
with the app.

## Build and run

```sh
cd Tools/capture-probe
swift build -c release
.build/release/capture-probe <command>
```

Requires an Apple silicon Mac with macOS 26 or later. The first run from a terminal may ask for Microphone and
System Audio Recording permission for the terminal application.

## Commands

| Command | Purpose |
| --- | --- |
| `processes [--watch]` | Print the processes that currently use a microphone, with the bundle identifier Lean Memo resolves for each. `--watch` keeps running and prints every change (event driven, no polling). |
| `hold-mic --seconds N` | Keep the default input device running for N seconds, as a stand-in call app. |
| `record --seconds N --out PATH [--mute-at S] [--pause-at S --resume-at S]` | Record the microphone (left) and system audio (right) into a 24 kHz stereo AAC `.m4a`, printing levels once per second. SIGINT and SIGTERM finalise the file. |

Example: in one terminal run `capture-probe processes --watch`, in another `capture-probe hold-mic --seconds 5`.
