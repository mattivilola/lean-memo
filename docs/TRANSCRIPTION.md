# How Lean Memo transcribes a recording

This describes the speech layer for reviewers: `Sources/LeanMemoSpeech` (pure Swift, no model), `Sources/LeanMemoWhisper`
(whisper.cpp) and `Sources/LeanMemoWorker` (the worker executable). Everything runs on the Mac and nothing is sent anywhere.

## Pipeline

1. The app starts `LeanMemoWorker` as a child process and writes one `WorkerJob` as a line of JSON to its stdin: the audio
   file, the speech model file, the voice-activity model file, the language (`auto` or an ISO 639-1 code) and an optional
   vocabulary prompt (names and terms).
2. The worker decodes the session file one channel at a time to 16 kHz mono (`SessionAudioReader`): channel 0 is the
   microphone, channel 1 is what the Mac plays. A mono file is the microphone only. Pieces are small and the file is never
   held in memory as a whole.
3. Each channel is cut into windows (`WindowPlanner`) and each window is transcribed independently (`WhisperTranscriber`).
   The microphone runs first, then the system audio.
4. `TranscriptMerger` cleans the segments, removes the microphone's copy of the call and sorts the result.
5. The worker writes `progress` lines while it runs and one `finished` (segments, dominant language, model name, audio
   duration, elapsed time) or `failed` line at the end, then exits.

`WorkerClient` (in `LeanMemoSpeech`) is the app's side: it runs the executable at utility quality of service, yields the
events as an `AsyncThrowingStream`, and ends the stream with a typed `WorkerError` on a crash, a non-zero exit, a malformed
line or an exit without `finished` or `failed`. `finished` and `failed` are delivered only after the process has exited.
Cancelling the consuming task sends the child SIGTERM, and SIGKILL after 3 seconds if it is still there. The worker also
accepts `--job <file.json>` instead of stdin, which is handy for running it by hand.

## Why a separate process

Inference needs about 1.4 GB of memory and runs for minutes. If the model crashes or the system kills the process for
memory, only the transcript job fails; a recording in progress is not affected. The app target does not link
`LeanMemoWhisper` and must not: only `LeanMemoWorker` and the tests do.

## Windows

- A window is at most 5 minutes (4,800,000 samples, about 19 MB), so memory per channel is bounded by one window.
- A window ends at the middle of the quietest 100 ms frame within its last 20 seconds, so words are not cut. If every frame
  there is equally loud, it ends at the 5 minute limit. Segment times are offset by the window start.
- A window whose peak level is below -60 dBFS (0.001) is not given to the engine, so a silent channel produces no text
  and costs no time.
- Windows are independent (`no_context`): nothing is carried from one window to the next. The vocabulary prompt is passed
  to every window and, with `carry_initial_prompt`, to every 30 second decode step inside it.
- Language `auto` is detected per window. The language of a transcript is the one with the most speech, by total segment
  duration.

## Echo removal

With speakers, the microphone also hears the call, about 22 dB quieter, so the same sentence can appear on both tracks. A
microphone segment is dropped when:

- it overlaps system segments in time, with 1.5 seconds of tolerance on both sides, and
- at least 70 % of its words are contained, as a multiset, in the words of those system segments. Words are lower-cased
  with punctuation removed; letters keep their diacritics, so `ä` and `a` are different words. Segments of one or two
  words are dropped only if all of their words are contained.

Segments with empty text and whisper.cpp's bracketed non-speech tags (`[BLANK_AUDIO]`, `[Music]`, `(music)`) are dropped.
The result is sorted by start time, the system track first when two segments start together.

## Engine settings

whisper.cpp v1.9.6 (commit `96ec4d9823e9d0211944172da35f9f29134af990`), built from source by `script/build_whisper.sh` with
Metal and Accelerate. Greedy decoding, no translation, Metal on, `min(8, cores)` threads, whisper.cpp's built-in voice
activity detection on (it removes non-speech before decoding and maps the times back).

## In the app

Every finished recording becomes a transcript without anything to click, once the speech model is on the Mac.

- **The queue** (`TranscriptionQueue`, an actor in `LeanMemoSpeech`) runs one job at a time, oldest recording first. It starts
  at launch, when a recording ends, when the model is installed, when the recordings folder changes and when a pause lifts. A
  recording sets the session's transcript to `running` when its job starts, `done` when the segments are saved and `failed`
  when the worker fails, crashes or the audio file is gone. A session left `running` by a quit is picked up again at launch.
- **Recording comes first.** While a recording is in progress, or the Mac is in Low Power Mode, nothing starts. A job that is
  running is stopped, its worker terminated, and its session goes back to `pending`. Without the model, sessions stay
  `pending` and nothing fails.
- **A change of recordings folder** stops the running job and writes nothing to the old library; the session stays `running`
  there and is picked up when that library is opened again.
- **Retry** sets a `failed` session back to `pending`; transcribing again does the same for a `done` one, and its old segments
  stay until the new ones replace them.
- **Settings** hold the language (`auto`, `en`, `fi` or `es`) and a list of names and terms that becomes the job's prompt.
- **The worker** is `Contents/MacOS/LeanMemoWorker` in the app. `script/package_app.py` signs it with the hardened runtime
  and no entitlements before it signs the app, so the app's signature seals it.

## Search

The Library's search field looks in session titles and in transcripts.

- **The index** is an SQLite FTS5 table, `segment_fts`, over `segment.text` (migration `v4`). It is an external-content table:
  the text is not stored a second time, and triggers on `segment` keep the index in step when segments are inserted, changed
  or deleted. Deleting a session removes its segments through the foreign key, and so its entries. Opening a database from
  before `v4` fills the index from the segments it already has.
- **Trigram tokenizer**, case-insensitive and diacritic-insensitive. A search matches any part of a word, so `budjet` finds
  `budjetissa` without a stemmer, which Finnish needs because its words inflect. `resume` finds `résumé`.
- **What matches.** The text is split into terms at whitespace. A session is listed when every term is in its title, or when
  one transcript segment contains every term. The terms are not looked for in different segments of the same session, and
  their order does not matter. In the open transcript, a paragraph (merged segments, as it is read) matches when its text
  contains every term, and the match stepper and the highlights follow those paragraphs. The count on a row is the number of
  matching segments, so it can be larger than the number of matching paragraphs.
- **The 3-character rule.** A trigram index cannot answer a term shorter than three characters, so such terms are left out of
  the transcript search; they still have to be in the title for a title match. A search made only of short terms is a title
  search.
- **Queries are never SQL.** Each term goes to FTS5 as a quoted string, so characters such as `"`, `*` or `AND` are plain text.
- **Speed.** On an Apple M3 Max, with 1,000 sessions and 500,000 segments, a search takes about 30 to 100 ms, depending on how
  many segments match. Building the index for those segments takes about 4 s, once. `LEANMEMO_SEARCH_BENCHMARK=1 swift test
  --filter TranscriptSearchSpeedTests` runs the measurement.

## Model files

The worker takes both paths from the job; nothing downloads at run time. The app downloads the two files from Settings →
Transcription. They are release assets of the public repository `mattivilola/lean-memo-models` (tag `models-1`), copies of the
files listed below, and they are the only thing the app ever downloads from GitHub. They live in
`~/Library/Application Support/com.mattivilola.leanmemo/Models/`, outside the recordings folder, so they are never moved,
synced or counted as recordings. `-modelsPath <folder>` on the command line uses another folder, for tests and manual runs.

`AllowListedHTTPClient.download` streams a file to `<name>.part`, asks for the rest with a `Range` request when a `.part`
file is there, and moves the file into place only when its size and SHA-256 are right; otherwise it deletes the partial file.
Cancelling keeps the partial file for the next try. GitHub redirects to `release-assets.githubusercontent.com`, so both hosts
are on the network allow-list.

| File | Used for | Licence | Source | SHA-256 |
|---|---|---|---|---|
| `ggml-large-v3-turbo-q8_0.bin` (874,188,075 bytes) | speech recognition (Whisper large-v3-turbo, 8-bit) | MIT | https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q8_0.bin | `317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1` |
| `ggml-silero-v5.1.2.bin` (885,098 bytes) | voice-activity detection (Silero VAD v5.1.2 in ggml format) | MIT | https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin | `29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf` |

## What is logged

`os.Logger`, subsystem `com.mattivilola.leanmemo`, category `worker`: that the worker could not be launched, the exit status
or signal of a worker that ended without a result, a malformed output line, that a transcription failed, and error messages
from whisper.cpp (which name files, not content). Transcript text, prompts and audio contents are never logged. The
worker's stderr carries no more than that.

## Tests

`make test` runs the unit tests: the window planner, merger, audio reader (generated files), pipeline (with a fake engine),
protocol types and `WorkerClient` (with shell scripts as fake workers). The end-to-end tests need the real models and Finnish
speech clips and are skipped unless these variables are set:

```
LEANMEMO_SPEECH_MODELS=<directory with both model files>
LEANMEMO_SPEECH_DATA=<directory with sanity/clip1|clip2.m4a|.ref.txt and sanity-long/long.m4a|.ref.txt>
LEANMEMO_WORKER=<optional path to a LeanMemoWorker build, such as the release one>
swift test --filter EndToEndTests
```

## Measurements

Apple M3 Max (Mac15,10), 14 cores, 36 GiB, macOS 27.2.1. Model `large-v3-turbo-q8_0`, worker built with
`swift build -c release`, test host in debug.

| Case | Result |
|---|---|
| Left `clip1` (20 s), right `clip2` (23 s), both Finnish | word error rate 0 % on each track, language `fi`, both tracks end within 2 s of their clip |
| Echo: right `clip1`, left `clip1` at -22 dB delayed 46 ms followed by `clip2` at full level | microphone track holds `clip2` only (3.7 % word error rate, one word of 27), no microphone segment before `clip1` ends |
| 60 s of digital silence, stereo | no segments; 4.4 ms for the pipeline run after the model was loaded |
| 15 minute `long.m4a` as both channels, through `LeanMemoWorker` and `WorkerClient` | 907.7 s of audio transcribed in 67.3 s (13.5 audio seconds per wall second for the file, each second covering two channels; 27.0 per channel); word error rate 0.13 % (2 substitutions in 1,512 words); no run of missing or extra words anywhere, so no duplicated or missing passages at the window seams (three seams per channel); the identical microphone copy was removed completely |
| Peak memory of that run (`/usr/bin/time -l`) | 1,357,250,560 bytes maximum resident set size, 1,450,674,168 bytes peak memory footprint |

Not measured: model load time on its own, a run on speech in other languages, and noisy or overlapping speech. The word error
rate is a plain comparison of lower-cased words with punctuation removed.
