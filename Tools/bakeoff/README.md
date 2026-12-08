# bakeoff

`bakeoff` compares speech-to-text engines on your own recordings, so the speech model for Lean Memo is chosen on real Finnish and mixed Finnish/English meetings. It measures accuracy, speed, memory and a few failure modes, and evaluates the decision rule below on the numbers. It runs fully offline. The only network use is downloading model files from Hugging Face.

The tool is open source (AGPL-3.0-or-later). Models, recordings, references and results are private and live in the git-ignored `internal/bakeoff/` directory of the checkout.

## Build

whisper.cpp publishes no Swift package at the pinned version, so its static XCFramework is built from source by `script/build_whisper.sh` at the repository root (needs `cmake` and full Xcode; takes a few minutes the first time). The script builds whisper.cpp v1.9.6 with Metal into `.vendor/` at the repository root, shared with the Lean Memo package, and does nothing when that build is current.

```
script/build_whisper.sh
cd Tools/bakeoff
swift build -c release
swift test
```

The executable is `.build/release/bakeoff`. Commands find `internal/bakeoff/` by walking up from the current directory, so run them anywhere inside the checkout.

## Engines

| ID | Model | Runtime | Long audio |
|---|---|---|---|
| A | Whisper large-v3-turbo, q8_0 ggml | whisper.cpp, Metal | whisper.cpp's own sliding 30 s window |
| B | Whisper large-v3-turbo (fp16 Core ML, `openai_whisper-large-v3-v20240930_turbo`) | WhisperKit | WhisperKit's own 30 s seek loop |
| C | GAIK-project/whisper-large-v3-fi-dialects | whisper.cpp, Metal | as A |
| D | Finnish-NLP/whisper-large-finnish-v3 (ggml) | whisper.cpp, Metal | as A |
| E | Parakeet TDT 0.6B v3 | FluidAudio, Core ML | FluidAudio's overlapping 15 s windows with silence-aligned starts |
| F | Parakeet Ultra | FluidAudio, Core ML | as E |

No engine uses a splitter of our own. All of them handle a 15 minute file with the runtime's own long-form support.

`bakeoff models` lists each engine, whether its model is present, its location, its size and the command that fetches it. `bakeoff fetch <ID>` downloads one model into `internal/bakeoff/models/` (A, B, D, E, F). Files with a known hash (A, D) are verified against their SHA-256. Engine C has no download; see "Engine C" below.

To use a model somewhere else, pass `--model ID=PATH` (repeatable) to `models`, `run` and `draft`. For C and D, `PATH` is the ggml file. Engines whose model is absent are skipped with a line in the output and in the report.

Engines B, E and F load their models lazily, and the first call is slow. Every engine runs one warm-up transcription of 2 s of silence inside `prepare()`, so that cost counts as model load time and not as speed.

## Dataset

A directory (normally `internal/bakeoff/data/<name>/`) with, per recording `NAME`:

| File | Required | Content |
|---|---|---|
| `NAME.m4a`, `NAME.wav` or `NAME.caf` | yes | The recording. Stereo is fine; Lean Memo records the user's microphone on the left and the other participants on the right. |
| `NAME.ref.txt` | yes | Hand-corrected reference transcript, UTF-8, plain text. Files without it are skipped. |
| `NAME.terms.txt` | no | One name or term per line that must be written exactly: people, clients, product names. |
| `NAME.lang` | no | `fi`, `en` or `auto`. Without it, `--language` applies (default `auto`). |

Audio is decoded once with AVFoundation to 16 kHz mono Float32 and the same samples go to every engine. `--channel left|right|mix` selects what is transcribed (default `mix`, the average of all channels). `left` and `right` fail on mono files.

### Making references

1. Pick recordings that look like your real meetings. Include Finnish, English and mixed ones. Use at least 3 files and 20 minutes in total, otherwise the report says the dataset is too small.
2. Draft a first pass: `bakeoff draft --engine A --audio NAME.m4a --out NAME.ref.txt` (add `--language fi` and `--channel` as needed). The draft has one segment per line.
3. Listen to the audio and correct the text by hand. Fix every word, including names and numbers. Write what was actually said.

A reference drafted from one engine is biased toward that engine: its mistakes are easy to overlook while correcting, which makes that engine look better. The command prints this warning. Check the corrected text against the audio, and if you can, correct from the audio first and use the draft only as a typing aid.

Write numbers the way the engines are likely to (digits or words) and be consistent: the normaliser does not convert between them, so "kolme" and "3" count as different words.

## Commands

```
bakeoff models [--models-dir DIR] [--model ID=PATH]
bakeoff fetch ID [--models-dir DIR]
bakeoff run --dataset DIR [--engines A,B,E] [--channel mix] [--language auto] [--out DIR]
            [--min-rtf 1.0] [--max-memory-gb 8] [--models-dir DIR] [--model ID=PATH]
bakeoff draft --engine ID --audio FILE --out FILE.ref.txt [--channel mix] [--language auto]
```

`run` decodes the dataset, then starts one child process per engine (`bakeoff run-one`, an internal command), so memory and crashes are isolated. A crashed or failing engine is reported as `failed` with the reason and a log in `logs/`; the other engines still run.

Output in `--out` (default `internal/bakeoff/results/<timestamp>/`):

- `NAME.ID.txt` and `NAME.ID.json`: hypothesis text (one segment per line) and the segments with start, end and text.
- `results.json`: all numbers, tool version, machine model, macOS version, model SHA-256 hashes and the evaluated decision.
- `report.md`: one table per metric and the decision rule at the end.
- `logs/engine-ID.log`: the engine's stdout and stderr.

## Metrics

**Normaliser** (used by every text metric): Unicode NFC, lowercase, then every character that is not a letter (including å ä ö), digit or combining mark becomes a space, except an apostrophe between two letters or digits, which is kept. Whitespace is collapsed. So `10.000` becomes `10 000`, `EU-maiden` becomes `eu maiden` and `don't` stays `don't`. Numbers are not converted between digits and words.

**WER**: Levenshtein alignment of normalised words, with substitutions, deletions and insertions counted separately. WER = (S + D + I) / number of reference words. Aggregates sum the counts over files before dividing, so long files weigh more. With an empty reference, WER is 0 if the hypothesis is empty and 1 otherwise.

**CER**: the same alignment on the characters of the normalised text with all spaces removed, so differences in word boundaries are not counted as edits. CER = (S + D + I) / number of reference characters without spaces.

**Term accuracy**: for each line of `NAME.terms.txt`, the expected count is its number of occurrences in the reference; the found count is its number of occurrences in the hypothesis, capped at the expected count. Matching is case-insensitive after NFC, and an occurrence must not be directly preceded or followed by a letter or digit, so an inflected form (`Nokialla` for `Nokia`) is a miss: list the inflected forms you care about as separate lines. Terms absent from the reference are ignored. Accuracy = found / expected, summed over terms and files.

**Speed**: audio seconds divided by wall seconds of the transcription call (x real time). Model load, including the warm-up run, is reported separately.

**Peak memory**: measured inside the engine's own process at the end of its run, as the peak resident size (`getrusage`) and the peak physical footprint (`proc_pid_rusage`). The footprint also covers memory mapped for Core ML and Metal. Core ML may place some work in system services outside the process, which neither number includes, so treat Core ML figures (B, E, F) as lower bounds. The decision rule uses the larger of the two.

**Words invented in silence**: the audio is cut into 20 ms frames; a frame is silent when its RMS is below 0.003 (about -50 dBFS). A silent span is a run of silent frames of 2 s or more. The metric counts the words of hypothesis segments whose start and end both lie inside one silent span. It depends on the engine's segment timestamps, and the fixed threshold fits clean recordings better than recordings with a high noise floor.

**Timestamps usable**: yes when, on every file, there is at least one segment, segment starts never decrease, every segment has `0 <= start <= end`, and `end` is at most the audio length plus 0.5 s. Parakeet has no segments of its own, so FluidAudio's word timings are grouped into segments that break at pauses of 1 s or more and after `.`, `?` or `!`.

## Decision rule

The report evaluates this rule mechanically on the aggregated numbers:

> The default stays Whisper large-v3-turbo (A or B, whichever is better) unless another model is at least 15 % relatively better in WER on this dataset at acceptable speed and memory. Parakeet (E or F) becomes the live-preview engine if it is at least 5 times faster than turbo and its WER is within 5 absolute points of turbo. "Finnish+" is whichever of C or D wins by the first rule.

How the tool reads it:

- Turbo is the one of A and B with the lower WER.
- A model replaces turbo when `(turbo WER - model WER) / turbo WER >= 0.15` and it is acceptable. The rule does not define "acceptable", so the tool uses at least 1.0x real time and at most 8 GiB peak memory. These are our assumptions: change them with `--min-rtf` and `--max-memory-gb` and the report prints the values it used.
- Among the models that replace turbo, the one with the lowest WER becomes the default. Finnish+ is the best of C and D that replaces turbo.
- A Parakeet engine (E or F) is the live-preview engine when its speed is at least 5 times turbo's and its WER minus turbo's is at most 0.05. If both qualify, the one with the lower WER is chosen.
- Engines that were skipped or failed take no part. If neither A nor B has results, the rule is not evaluated.
- With fewer than 3 files or less than 20 minutes of audio in total, the report says the dataset is too small to support a decision and the outcome is not a recommendation.

## Model sources and licences

| ID | Source | Licence |
|---|---|---|
| A | https://huggingface.co/ggerganov/whisper.cpp (`ggml-large-v3-turbo-q8_0.bin`), derived from OpenAI Whisper | MIT |
| B | https://huggingface.co/argmaxinc/whisperkit-coreml (`openai_whisper-large-v3-v20240930_turbo`), derived from OpenAI Whisper | MIT |
| C | https://huggingface.co/GAIK-project/whisper-large-v3-fi-dialects | Apache-2.0 |
| D | https://huggingface.co/Finnish-NLP/Finnish-finetuned-whisper-models-ggml-format (`ggml-model-fi-large-v3.bin`), from https://huggingface.co/Finnish-NLP/whisper-large-finnish-v3 | Apache-2.0 |
| E | https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml, Core ML conversion of NVIDIA Parakeet TDT 0.6B v3 | CC-BY-4.0 |
| F | https://huggingface.co/FluidInference/parakeet-ultra-coreml, Core ML build of moondream/parakeet-ultra | CC-BY-4.0 |

Parakeet weights are CC-BY-4.0 and require attribution (NVIDIA for Parakeet TDT 0.6B v3 and moondream for Parakeet Ultra) wherever they ship. The licences above are those stated on each model card; confirm them before shipping a model.

Libraries, pinned in `Package.swift` and `script/build_whisper.sh`: whisper.cpp v1.9.6 (commit `96ec4d9823e9d0211944172da35f9f29134af990`), WhisperKit 1.1.1, FluidAudio 0.18.6, swift-argument-parser 1.8.2.

## Engine C

The GAIK model is published as Hugging Face safetensors only, so it must be converted to ggml once. Use a Python virtual environment inside `internal/bakeoff/`, and do not install packages globally.

```
cd internal/bakeoff
mkdir -p convert && cd convert
python3 -m venv .venv && source .venv/bin/activate
pip install torch transformers numpy

git clone https://github.com/openai/whisper
git clone --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp   # or reuse ../vendor/whisper.cpp
git clone https://huggingface.co/GAIK-project/whisper-large-v3-fi-dialects     # needs git-lfs

python3 whisper.cpp/models/convert-h5-to-ggml.py ./whisper-large-v3-fi-dialects ./whisper .
mv ggml-model.bin ../models/ggml-gaik-whisper-large-v3-fi-dialects.bin
```

The script takes the model directory, a checkout of `openai/whisper` (for the mel filter bank) and an output directory, and writes `ggml-model.bin` (f16). Then `bakeoff models` shows C as present. Pin the package versions you used in `internal/bakeoff/NOTES.md`. The converted file can be quantised with whisper.cpp's `quantize` tool if a smaller size is wanted, but then it is no longer comparable to D, which is f16.

## Limits

- Core ML engines run partly outside the process, so their memory figures are lower bounds (see Peak memory).
- whisper.cpp runs with greedy decoding and default thresholds. WhisperKit runs with its default decoding options.
- Segment timestamps from different engines have different resolution, which matters for the silence metric.
