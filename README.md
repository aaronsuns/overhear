# overhear

A macOS menu-bar app that transcribes your online meetings on your own Mac, in real time,
whether or not the meeting itself has transcription turned on.

It records two sides separately: **you**, from your microphone, and **everyone else**, from the
meeting app's sound. Both go through a speech model that runs on the Mac. The text appears in a
live window within a couple of seconds and is saved as a Markdown file you can read, search or
hand to an AI later.

- Works with Microsoft Teams and Zoom (any app can be added in Settings).
- English, Swedish and 23 other European languages, detected automatically.
- Nothing leaves your Mac. No account, no cloud service, no API key.

## Status

Early. Recording is started and stopped by hand from the menu bar. Telling the other speakers
apart, naming them, and starting by itself when a meeting begins are planned.

## Before you use it

- **Tell people.** Recording a conversation may need the others' consent where you live or work.
  overhear does not announce itself in the meeting.
- **Muting doesn't stop it.** Your microphone is recorded even while you are muted in the meeting
  app, so what you say on mute ends up in the transcript.
- **Use headphones.** With speakers, your microphone also hears the others. overhear drops lines
  that are clearly echoes, but headphones give a cleaner transcript.

## What you get

A file per meeting, such as `2026-12-19-1153-weekly-sync.md`:

```
---
title: "Weekly sync"
start: 2026-12-19T10:53:02Z
end: 2026-12-19T11:20:40Z
app: "Microsoft Teams"
...
status: final
---

[00:00:04] Others: To test your call quality, record a short message after the beep.
[00:00:15] Sam: Testing, testing, testing this application.
```

`status` is `live` while recording and `final` once stopped. A recording also stops by itself
after 15 minutes without speech or after 4 hours; the file then says why (`stopped:`).

Each meeting's audio is kept for 30 days, compressed (a few MB an hour), in a separate folder, so
a meeting can be transcribed again with a better model. It never goes into the transcripts
folder, which may be a git repository.

## Requirements

- macOS 14.4 or later, Apple silicon. An M1 with 8 GB is the minimum.
- About 1.5 GB of disk for the speech model, downloaded on first use.
- Permissions, asked for on first use: **Microphone** and **System Audio Recording**.

## Build and run

Needs the Swift 6 toolchain (Xcode or the Command Line Tools).

```
scripts/build-app.sh            # builds and signs dist/overhear.app (ad hoc)
open dist/overhear.app
scripts/test.sh                 # unit tests
OVERHEAR_MODEL_TESTS=1 scripts/test.sh   # also runs the real models (downloads them)
```

`overhear-probe` (`swift run overhear-probe`) is a command-line helper for debugging capture:
`record <seconds>` shows levels and sample rates per second, `transcribe <file>` runs the live
model over a recording, `compress <in.caf> <out.m4a>` compresses a raw track.

## Settings

Stored in `~/Library/Application Support/overhear/settings.json`. Every key is optional, and
most can be changed in the Settings window.

| Key | Default | Meaning |
|---|---|---|
| `outputFolder` | `~/Documents/overhear` | Where transcripts go |
| `myName` | `Me` | Your name in transcripts |
| `micDeviceUID` | none | Microphone to use; none follows the meeting app's microphone |
| `meetingAppBundleIDs` | Teams (new and classic), Zoom | Apps whose sound is recorded |
| `asrModel` | `nemotron-unified-0.6b` | Live speech model |
| `keepAudioDays` | `30` | Days to keep each meeting's audio; `0` keeps none |
| `audioFolder` | `~/Library/Application Support/overhear/recordings` | Where kept audio goes |
| `stopAfterQuietMinutes` | `15` | Stop when nobody has spoken this long; `0` never |
| `maxRecordingMinutes` | `240` | Stop at this length; `0` no limit |

## How it works

- The meeting app's sound is captured with a Core Audio process tap, which follows whatever
  output device the app uses (for example AirPods), without changing anything in the call.
- The microphone is read with an input-only device callback that follows the meeting app's
  input device.
- The real sample rate is measured from callback timestamps, because Bluetooth headsets in call
  mode report one rate and deliver another.
- Speech recognition uses [FluidAudio](https://github.com/FluidInference/FluidAudio) with
  NVIDIA's Nemotron Unified ASR 0.6B streaming model on the Neural Engine.

## Licence

Apache License 2.0. See [LICENSE](LICENSE). Third-party components and model licences are listed
in [NOTICE](NOTICE).
