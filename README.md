<p align="center"><img src="Support/AppIcon-1024.png" width="128" alt="overhear icon"></p>

# overhear

A macOS menu-bar app that transcribes your online meetings on your own Mac, in real time,
whether or not the meeting itself has transcription turned on.

It records two sides separately: **you**, from your microphone, and **everyone else**, from the
meeting app's sound. Both go through a speech model that runs on the Mac. The text appears in a
live window within a couple of seconds and is saved as a Markdown file you can read, search or
hand to an AI later.

- Works with Microsoft Teams. Other apps can be added in Settings; automatic start and stop is
  only measured with Teams so far.
- English, Swedish and 23 other European languages, detected automatically.
- Nothing leaves your Mac. No account, no cloud service, no API key.

**[Download the latest version](https://github.com/aaronsuns/overhear/releases/latest)** (macOS 14.4 or
later, Apple silicon). It is free; see [Install](#install) for the one extra click macOS asks for.
Website and guides: [overhear.zexa.se](https://overhear.zexa.se).

<p align="center"><img src="docs/images/live-transcript.png" width="760" alt="The live transcript window, with each speaker's lines under their name"></p>

<p align="center">
  <img src="docs/images/menu.png" width="300" alt="The overhear menu">
</p>

Name a voice once, and overhear recognises it in later meetings, while the meeting runs as well
as after it:

<p align="center"><img src="docs/images/name-speakers.png" width="760" alt="The Name speakers window, one card per voice"></p>

<p align="center"><img src="docs/images/settings.png" width="760" alt="Settings, with the voices overhear knows"></p>

The people in these screenshots are made up; their voices are the Mac's own `say` voices.

## Status

Early. Recording starts and stops by itself with your meetings, and after each meeting the other
voices are told apart (Speaker 1, Speaker 2…). Name a voice once and later meetings use the
name, during the meeting as well as after it.

## Automatic recording

- Recording starts when a meeting app has had its microphone on for 3 seconds, and stops
  20 seconds after both its microphone and its sound are off. Muting doesn't end it: the
  meeting's sound keeps it going.
- A ringtone, a notification sound or a video never starts a recording.
- A notification says when recording starts, with **Don't record this one**, which deletes
  that meeting's transcript and audio. The menu has the same button.
- Stopping a recording by hand lasts until that meeting ends. A recording you start by hand is
  never stopped by the meeting ending.
- Two calls less than 20 seconds apart become one recording.
- With **Use the calendar event** on (Settings, asks for calendar access), the file is named
  after the event in progress, from the calendars in the Mac's Calendar app. After the meeting
  the transcript's `attendees` come from the event, a voice named with a first name ("Anna")
  becomes the only invitee with that first name ("Anna Berg") in that transcript, and the Name
  speakers window offers the invitees as names. The calendar is read when the after-meeting pass
  finishes.
  Other meetings are called "Meeting".
- Turn it all off with **Record meetings automatically** in Settings.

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

[00:00:04] Speaker 1: To test your call quality, record a short message after the beep.

[00:00:15] Sam: Testing, testing, testing this application.
```

While recording, the other side's lines say who spoke: `Speaker 1`, `Speaker 2`…, or the name of
a voice you have named once overhear has heard about four seconds of it (it checks every 20
seconds); lines shown as `Speaker 1` before then get the name too. This tells up to four voices
apart and labels each line about three seconds after it is said. When the meeting ends, overhear
transcribes it again with a more accurate model (Parakeet TDT v3) and tells the other voices
apart, then rewrites the file with `Speaker 1`, `Speaker 2`… This takes a minute or so, runs on
the Mac in the background, and waits if another meeting starts. `status` is `live` while
recording, `processing` during that pass and `final` after it. If the pass fails, the live
transcript stays and the file says why (`final_pass_error:`). A recording you started by hand
also stops by itself after 3 minutes without speech (Settings), and any recording after 4 hours;
the file then says why (`stopped:`).

### Naming the speakers

Choose **Name speakers…** in the menu, pick a meeting, and type the names of the voices you
recognise (each one shows a couple of things they said, and **Listen** plays a few seconds while
the meeting's audio is kept). The transcript is rewritten with the names, and overhear remembers
the voices: in later meetings a voice that sounds close enough to a named one gets that name by
itself, and the others stay `Speaker 1`, `Speaker 2`… If the pass split one person into two
voices, give both the same name. A wrong name can be corrected the same way; typing `Speaker 1`
back takes the voice out of the library again. Your own name is kept for your microphone.

Voices are kept only on this Mac, as numbers that describe how a person sounds (not audio):
named voices in `~/Library/Application Support/overhear/voices.json`, each meeting's voices for
30 days after the meeting in `voices/` beside it. **Settings → Voices** lists the names and forgets one.

Each meeting's audio is kept for 30 days, compressed (a few MB an hour), in a separate folder, so
a meeting can be transcribed again with a better model. It never goes into the transcripts
folder, which may be a git repository.

## Requirements

- macOS 14.4 or later, Apple silicon. An M1 with 8 GB is the minimum.
- About 2.5 GB of disk for the speech models, downloaded on first use.
- Permissions, asked for on first use: **Microphone** and **System Audio Recording**.
  Optional: **Notifications** and **Calendars**.

## Install

overhear isn't notarized by Apple: that needs a paid Apple Developer account ($99 a year). So
macOS warns about it the first time, because it can't check an app from the internet. Two ways to
run it that cost nothing:

### Download it

1. Download **overhear-&lt;version&gt;.dmg** from the
   [latest release](https://github.com/aaronsuns/overhear/releases/latest), open it and drag
   **overhear** into **Applications**.
2. Double-click overhear in Applications. macOS says "Apple could not verify overhear is free of
   malware"; click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to "overhear was blocked", click
   **Open Anyway** and confirm with your password. You do this once.

Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/overhear.app`, then open it
normally. Either way, do this only for a build you trust: that check is what notarization would
have done for you. (On macOS 14, Control-click → **Open** also works; macOS 15 removed it.)

A downloaded build is signed ad hoc, so after installing a new version macOS asks for the
permissions again. The version is shown at the bottom of the menu.

### Build it yourself

Needs Swift 6.2 or later: Xcode 26, or its Command Line Tools (`xcode-select --install`).

```
git clone https://github.com/aaronsuns/overhear.git
cd overhear
scripts/make-signing-identity.sh   # once, optional: a local signing certificate (asks for your password)
scripts/build-app.sh               # builds and signs dist/overhear.app
open dist/overhear.app             # or move it to /Applications first
```

An app you build on your own Mac isn't marked as downloaded, so macOS opens it without a
warning.

macOS remembers the app's permissions (microphone, system audio, notifications, calendar) per
signing identity. With the local certificate from `make-signing-identity.sh`, a rebuilt app
keeps them. Without it the build is signed ad hoc, and macOS asks again after every build.
overhear asks for all of them when it launches, so no dialog interrupts a meeting.

## Development

```
scripts/test.sh                          # unit tests
OVERHEAR_MODEL_TESTS=1 scripts/test.sh   # also runs the real models (downloads them)
swift scripts/make-icon.swift            # redraws the app icon
scripts/quality.sh                       # speaking quality test (below)
```

### Speaking quality test

`scripts/quality.sh` checks the whole path from speech to labelled text. Each script in
`Tests/Quality/` is a short meeting written as `Voice: line`; the Mac's `say` voices speak it, the
audio goes through the same models as a real meeting, and the result is scored against the script:

- **words wrong**: word error rate of the final transcript,
- **speakers right**: share of lines the after-meeting pass gives to the right voice,
- **live speakers right**: the same for the labels the live window shows.

It fails when a score is past `Tests/Quality/limits.json`, and writes the scores to
`.build/quality-report.json`. The first run downloads the models; after that it takes under a
minute. Use voices that sound clearly different: the diarizer can merge similar ones.

### Website

`site/` is [overhear.zexa.se](https://overhear.zexa.se), a static site on Cloudflare Workers.
Edit the text in `site/pages.py`, run `python3 site/pages.py` to regenerate `site/public`, and
deploy with `cd site && npx wrangler@4 deploy`.

### CI and releases

- **CI** (every push and pull request): unit tests and an app build.
- **Speaking quality**: only when a change can affect transcripts (the ASR, core and audio code,
  the package versions, the quality scripts), once a week, and on demand from the Actions tab.
- **Release**: pushing a tag such as `v0.2.0` builds the app with that version and publishes a
  disk image and a zip on the Releases page (`scripts/package.sh` makes the same files locally).

`overhear-probe` (`swift run overhear-probe`) is a command-line helper for debugging capture:
`activity <seconds>` shows the meeting apps' microphone and sound state and when a meeting
would start and end, `record <seconds>` shows levels and sample rates per second, `transcribe <file>` runs the live
model over a recording, `compress <in.caf> <out.m4a>` compresses a raw track.

## Settings

Stored in `~/Library/Application Support/overhear/settings.json`. Every key is optional, and
most can be changed in the Settings window.

| Key | Default | Meaning |
|---|---|---|
| `outputFolder` | `~/Documents/overhear` | Where transcripts go |
| `myName` | `Me` | Your name in transcripts |
| `micDeviceUID` | none | Microphone to use; none follows the meeting app's microphone |
| `meetingAppBundleIDs` | Teams (new and classic) | Apps whose sound is recorded (Zoom: `us.zoom.xos`) |
| `asrModel` | `nemotron-unified-0.6b` | Live speech model |
| `keepAudioDays` | `30` | Days to keep each meeting's audio; `0` keeps none |
| `audioFolder` | `~/Library/Application Support/overhear/recordings` | Where kept audio goes |
| `stopAfterQuietMinutes` | `3` | Stop when nobody has spoken this long; `0` never |
| `maxRecordingMinutes` | `240` | Stop at this length; `0` no limit |
| `autoRecord` | `true` | Start and stop recording with meetings |
| `useCalendarTitles` | `false` | Use the calendar event: title, attendees, full names |
| `speakersLive` | `true` | Label the other voices in the live transcript |
| `speakersAfterMeeting` | `true` | After each meeting, transcribe again, tell the other voices apart and name the ones you named before |

## How it works

- The meeting app's sound is captured with a Core Audio process tap, which follows whatever
  output device the app uses (for example AirPods), without changing anything in the call.
- The microphone is read with an input-only device callback that follows the meeting app's
  input device.
- The real sample rate is measured from callback timestamps, because Bluetooth headsets in call
  mode report one rate and deliver another.
- Speech recognition uses [FluidAudio](https://github.com/FluidInference/FluidAudio) with
  NVIDIA's Nemotron Unified ASR 0.6B streaming model on the Neural Engine.
- After the meeting, both tracks are transcribed again with Parakeet TDT v3, and the others track
  goes through FluidAudio's offline speaker diarization (pyannote community-1). Each word gets the
  voice heard at that moment; your own track needs none, since it is only you.
- During the meeting, the others track also goes through FluidAudio's streaming Sortformer
  (NVIDIA, four speaker slots, 2 s chunks, under 3 % of real time on an M1 Pro). Every 20 s the
  longest recent speech of each unnamed slot (up to 15 s, from the last 3 minutes) is embedded
  with the same model as the voice library and compared with it.
- The diarizer also gives each voice an embedding (256 numbers). A named voice keeps up to ten,
  one per meeting it was named in; a voice in a new meeting gets the name whose closest sample is
  within a cosine distance of 0.4, each name at most once per meeting.

### Known limitation: live names on short replies

The live window sometimes puts the wrong name on a short reply ("yeah", "no", "exactly"). The
transcript written after the meeting is not affected: it is made from the whole recording.

- **How often:** replaying two real meetings with five people (others track, December 2026), about
  85 % and 77 % of the other side's lines had the right name in the live window. Most of the rest
  were a real name, but the wrong one.
- **Why:** in those lines the live diarizer heard only 0.3–1.5 s of speech. That is below the
  1.5 s a turn needs for its own voice check (`checkFrom` in `LiveSpeakerTracker`), so the line
  takes the name of the slot Sortformer put it in, and Sortformer often puts a short reply in
  another voice's slot. Overlapping speech caused only 3 of 15 such lines in one meeting, and no
  wrong name came from a voice check.
- **Tried:** checking turns from 1.0 s or 1.2 s changed nothing in either meeting; an embedding of
  that little speech can't tell the voices apart.
- **If it ever matters:** hold a short line back until the next turn shows whose slot it is, or
  move to a live diarizer with more than four slots. Measure first with
  `overhear-probe live-speakers <others.m4a> --library voices.json --name <you> --misses --compare <meeting.md>`,
  which prints the score and, for each wrong line, its slots, overlap and voice matches.

## Support

overhear is free, and the source is public. If it saves you time and you'd like to say thanks, you can
[buy me a coffee or send Bitcoin](https://zexa.se/support?ref=gh-overhear) or [support me on Ko-fi](https://ko-fi.com/aaronsuns). Stars, bug reports and ideas help just as much.

## Licence

[PolyForm Shield License 1.0.0](LICENSE). You can use overhear for anything, including at work, and read
and change the source. You can't sell it, or use it to build a product that competes with it. That makes it
source-available rather than open source. Releases v0.1.0 and v0.1.1 stay under Apache 2.0
([text](LICENSES/Apache-2.0-v0.1.x.txt)). Contributions will need a contributor licence agreement, so the
author can keep offering paid editions. Third-party components and model licences are listed in [NOTICE](NOTICE).
