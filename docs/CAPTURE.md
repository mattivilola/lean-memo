# How Lean Memo detects and records calls

This describes the audio layer (`Sources/LeanMemoCapture`) for reviewers. Everything runs on the Mac; the
library has no network code and no third-party dependencies.

## Detecting a call

Lean Memo does not read audio to detect a call. It asks Core Audio which processes are using a microphone.

- It listens for changes of the system's process list (`kAudioHardwarePropertyProcessObjectList`) and, for every
  process object, for changes of `kAudioProcessPropertyDevices`.
- On each notification it reads `kAudioProcessPropertyIsRunningInput` for each process and reports the set of
  processes with input running. There are no timers and no polling. Lean Memo's own process is excluded.
- The listener on `IsRunningInput` itself did not fire on the test machine (macOS 27.2.1); the `Devices`
  property does, so that is what is used.
- Each process is identified by its pid and a bundle identifier: the identifier of the outermost `.app` bundle
  containing the executable (so a browser helper maps to the browser), otherwise the identifier Core Audio
  reports, otherwise none.

## Recording

Per recording the app creates, and destroys when the recording ends:

1. A process tap (`CATapDescription`, global stereo tap that excludes Lean Memo's own process, private,
   unmuted). It captures the mix of everything the user hears from other apps, before output volume is applied.
2. A private aggregate device whose only sub-device is the default input device and whose tap list contains the
   tap, with drift compensation enabled. Private objects are not visible to other processes.
3. One IOProc on that aggregate device. In the real-time callback the microphone (channel 0) and the average of
   the tap channels are written into a lock-free ring buffer; the callback does nothing else apart from level
   metering. A writer thread converts to 24 kHz and encodes.

System audio capture needs the user's permission (System Audio Recording); the microphone needs Microphone
permission. Lean Memo does not capture the screen, the camera or any other process's memory.

## File

AAC-LC in an `.m4a` written with `AVAssetWriter`, 24 kHz, 2 channels (left microphone, right system audio),
48 kbit/s setting, movie fragments every 2 seconds. Measured on the test machine: about 0.4 MB per minute.
Pausing writes nothing, so the file is shorter than the wall-clock time; muting writes silence on the left
channel only.

## Failures and crashes

- If the app is killed or crashes, the operating system frees the tap and aggregate device. The fragmented file
  stays playable; a `kill -9` test lost at most about 2 seconds (see the test report for numbers).
- If the default input device, the aggregate's sample rate or stream format changes, or after the Mac wakes, the
  tap and aggregate are rebuilt and writing continues into the same file. If a rebuild fails, it is retried every second
  (up to 10 attempts, nothing is written meanwhile); only if all fail is the file finalised and an error reported. A short gap in the audio is possible.
- If the writer fails (for example the disk is full) the recording stops, the file is finalised as far as
  possible and an error is reported.
- If the tap delivers digital silence for 5 seconds while another process is playing audio, the recorder reports
  that system audio is silent. This is the symptom of a missing System Audio Recording permission, but it cannot
  be told apart from a call that is truly silent.

## Known limits

- Bluetooth headsets: the microphone is then usually limited to a narrow-band profile, so microphone quality is
  lower, and the sample rate of the aggregate follows that device. Not tested with a real headset.
- Speakers: the microphone hears the other side through the room. Measured on the test machine at moderate
  volume the echo was about 22 dB below the system channel; headphones remove it.
- The microphone indicator stays on while recording, also when the microphone is muted or paused, because the
  input device keeps running.
- Not verified here: denied permissions, input device switching, sleep and wake, output device switching, and a
  real call in Teams, Zoom or Meet.
