# Building Lean Memo

## Requirements

- macOS 26 or later on Apple silicon
- Xcode with Swift 6.2 or later

## Commands

```
make build   # build and sign dist/Lean Memo.app
make run     # build, then open the app
make test    # run the unit tests
```

## Signing

The build signs the app with the identity named in `CODESIGN_IDENTITY`. If that
identity is not in your keychain, which is the case for everyone except the
maintainers, the build signs ad hoc instead and prints a line saying so.

macOS ties microphone and audio-capture permissions to the signing identity.
With an ad-hoc signature, macOS asks for those permissions again after every
rebuild.

## Rebuilding while the app runs

The running app holds a lock on its bundle. `make build` refuses to replace the
bundle until you quit Lean Memo, so a recording is never interrupted by a build.

## Speech recognition

Transcription uses whisper.cpp, which is built from pinned source on your machine, so you need CMake
(`brew install cmake`) and full Xcode. `script/build_whisper.sh` clones the pinned version into `.cache/whisper.cpp`
and writes `.vendor/whisper.xcframework`; `make build`, `make run` and `make test` run it first. The first build
takes a few minutes, later ones skip it. See [TRANSCRIPTION.md](TRANSCRIPTION.md).
