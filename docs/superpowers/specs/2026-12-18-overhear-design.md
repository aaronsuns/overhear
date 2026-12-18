# overhear: design

Date: 2026-12-18. Status: draft for approval. "overhear" is a working name.

## Intent

Meeting apps only produce a transcript when someone turns it on, and often only the
organizer can read it. overhear is a macOS menu-bar app that transcribes every online
meeting the user joins, on their own Mac, whether or not the meeting has transcription
turned on. The user reads the transcript live during the meeting and keeps it as a
Markdown file afterwards, to catch what they missed and to ask an AI about it later.

It is a personal tool first, built to be open-sourced: nothing in it is specific to
one user, one company or one meeting app.

## Goals

- **Automatic.** Detects that a meeting has started in a configured app (Microsoft Teams
  by default; Zoom, Webex, Slack, browsers optional) and starts recording and
  transcribing without a click. Stops when the meeting ends. Manual start/stop is also
  available from the menu bar.
- **Invisible to the meeting.** No bot, no virtual audio device, no change to the
  meeting app's audio. Other participants and the meeting app cannot tell.
- **Live.** A transcript window shows text within a few seconds of it being said, and the
  Markdown file is updated as the meeting goes on.
- **Local and free.** Speech recognition and speaker separation run on the Mac. No
  audio or text leaves the Mac unless the user turns on an online naming provider.
- **Speakers.** The user's own voice is labelled with their name (it is a separate
  track). Other voices are separated into Speaker 1, 2, 3…, and named where possible.
- **Configurable storage.** The output folder is a setting. The default is
  `~/Documents/overhear`.
- **Light.** Must not make the Mac sluggish during a call.

## Non-goals (v1)

- Windows or Linux.
- Cloud speech recognition.
- Summaries, action items, editing UI. The transcript is the product; AI work on it
  happens elsewhere (the naming hook can be used for more, but that is the user's
  business).
- Joining meetings, or reading the meeting app's own transcript or chat.
- Several people sharing the user's mic (meeting-room use). The mic track is always one
  person, the user; it is not diarized. The expected setup is a headset at a desk
  (decided 2026-12-18).

## Anti-goals (failure even if it works)

- Any audible effect on the call, or the meeting app noticing.
- Keyboard or UI lag during a call.
- Sending audio or text anywhere by default.
- Silently losing a meeting: if recording fails, the user must see it.

## Constraints

- macOS 14.4 or later, Apple silicon (Core Audio process taps; Neural Engine models).
- Builds with the Swift toolchain and Swift Package Manager only; Xcode is not
  required. Release builds run on GitHub Actions macOS runners.
- Languages: whatever the speech model supports. Parakeet TDT 0.6B v3 covers 25 European
  languages including English and Swedish, with automatic language detection. Chinese,
  Japanese etc. are not covered by v1's default model.
- Licences: app code Apache-2.0. FluidAudio is Apache-2.0. Parakeet v3 is CC-BY-4.0
  (credit NVIDIA in NOTICE and the About box). Diarization models carry their own
  licences (Sortformer: NVIDIA Open Model License; pyannote community models): check
  each before bundling or downloading, and list them in NOTICE.
- Models are downloaded on first run into `~/Library/Application Support/overhear/models`,
  not shipped in the app.
- Nothing personal in the repo: no user names, paths, companies or hosts. A user's own
  settings live only in their settings file.

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | Native Swift menu-bar app, Core Audio process taps, FluidAudio (Parakeet + diarization on Core ML / Neural Engine) | Lightest during calls, single small app, best macOS integration. Mac only. |
| B | Tauri + Rust, Parakeet through ONNX | Could reach Windows later. Heavier on CPU/GPU during calls; diarization less mature in Rust. |
| C | Fork Meetily's free edition | Fast start, but its speaker separation and auto-start are paid features we would rebuild inside a large codebase we don't own. |

Aaron picked A on 2026-12-18: Mac only is fine; low load during calls matters.

## Design

### Parts

```
 meeting app audio ──► Process tap ─┐                       ┌─► live window
                                    ├─► Recorder (2 tracks) ─┤
 microphone ─────────► Mic capture ─┘     │                 └─► Markdown file (live)
                                          ▼
 Meeting detector ──start/stop──►  Live pipeline: ASR per track + live diarization (others)
                                          │
                                   meeting ends
                                          ▼
                       Final pass: batch ASR + diarization over the whole recording
                                          ▼
                       Known-voice matching ─► Naming provider (optional) ─► final file
```

### Meeting detection (built in)

- Watch Core Audio's per-process objects for the configured apps (bundle-id list in
  settings). A meeting is "on" when one of them has had microphone input running for
  a few seconds; "off" when input has stopped for a grace period (default 20 s, so mute
  toggles and device switches don't split a meeting).
- Browsers are opt-in, since a browser using the mic is not always a meeting.
- Meeting title: the calendar event overlapping now (EventKit, if the user allows
  calendar access), else the meeting app's window title, else "Meeting". Attendees from
  the calendar event, if any, are recorded for the naming step.
- A menu-bar indicator shows when recording is on. A notification on start, with a
  "don't record this one" action.

### Capture

- **Others:** a Core Audio process tap on the meeting app's output (all its processes,
  e.g. Teams' helper processes), mixed to mono 16 kHz for the models.
- **Me:** the default input device, captured separately.
- Both tracks are written to disk as they arrive (e.g. CAF/FLAC, one file per track) so a
  crash loses at most a few seconds, and so the final pass has the full audio.
- **Echo:** if the user is on speakers, the mic also hears the others. v1: detect
  overlap between the "me" text and the "others" text and drop the duplicate from
  "me"; recommend headphones in the README. Apple voice processing on our own mic
  capture is a builder's option to try, as long as it doesn't affect the meeting app.

### Live pipeline

- Streaming ASR per track (FluidAudio sliding-window manager with Parakeet TDT v3; model
  choice in settings, e.g. Parakeet Ultra).
- Streaming diarization on the "others" track only. Live labels may change; that's
  accepted live and fixed in the final pass.
- Output lines: `[hh:mm:ss] Name: text`, merged from both tracks in time order. Pending
  (not yet final) text is shown in the window but only finalized lines go to the file.
- Runs at a lower QoS than the UI and on the Neural Engine where possible.

### Final pass (after the meeting)

- Batch ASR and diarization over the full recording, at background priority. This
  gives the best transcript and stable speaker labels; it replaces the live transcript
  in the file (the live version is not kept separately).
- **Known voices (the main way speakers get names; no LLM needed).** A local voice
  library: name + speaker embeddings, in Application Support, never leaving the Mac.
  On by default; can be turned off and cleared.
  - *Recognise:* every speaker in a meeting (live and in the final pass) is matched
    against the library. A confident match gets the name; a weaker one is shown as
    `Anna?` until confirmed.
  - *Name an unknown voice:* a new voice shows in the live window as "Speaker 2 — new
    voice" with a short clip to play. The user types a name during or after the meeting;
    the file is rewritten with the name and the voice is saved.
  - *Name from samples:* pick a stretch of a speaker in a past meeting, or import an
    audio clip, and give a name.
  - *Learn:* each confirmed meeting adds embeddings to that person (capped, keeping a
    spread of mics and conditions), so recognition improves with use. Rename, merge two
    entries, and delete a person are supported.
  - Matching thresholds are tuned on real meetings in milestone 3.
  - *Learn from a reference transcript:* the user can import, or drop into a watched
    folder, a speaker-labelled transcript of the same meeting (WebVTT with speaker tags,
    as Teams and Zoom export). overhear aligns it with its own recording by time and
    text, assigns names to the matching speakers, and adds their embeddings to the
    library. How the file is obtained is outside the app (by hand, a script, or an AI
    assistant with access to the meeting service).
  - *Attendees narrow the match:* when the meeting's attendee list is known (calendar),
    matching prefers library entries for those people.
  - **Measure first.** Milestone 3 starts by measuring voice matching on a few real
    meetings that also have a reference transcript. If accuracy is poor, learning from
    reference transcripts becomes the main way the library is trained.
- Audio files: deleted after the final pass by default; setting to keep them (with a
  retention period).

### Naming providers (optional extra, later milestone)

Off by default, and not needed for the main flow: the voice library and manual naming
cover it. For voices still unnamed after that, a provider can guess from the transcript
and attendee list. The user chooses one:

- **None** (default): labels stay Speaker N unless the voice is known.
- **OpenAI-compatible endpoint**: any server speaking that API, including local ones
  (Ollama, LM Studio). URL and model in settings.
- **Anthropic API**: API key stored in the Keychain.
- **Command**: run a user-supplied command with the transcript path and attendee list,
  and read a JSON mapping from its output. Lets people use any CLI (for example Claude
  Code) without an API key in the app.

Providers return a mapping only; the app applies it. Low-confidence guesses are marked
(e.g. `Anna?`).

### Output

- One Markdown file per meeting in the output folder:
  `YYYY-MM-DD-HHMM-<title-slug>.md`.
- Front matter: title, start, end, app, language(s), attendees, speakers, model,
  overhear version, `status: live | final`.
- Body: transcript lines as above.
- Settings file: `~/Library/Application Support/overhear/settings.json`, editable in a
  settings window. Nothing personal has defaults in code.

### Permissions

Microphone, and system-audio capture (process tap; the "audio recording" privacy
permission). Calendar is optional. First-run screen explains each and that recording
others may need their consent where the user lives.

### Packaging

- SwiftPM executable + a script that assembles and signs `overhear.app` (ad-hoc locally;
  Developer ID and notarization when it goes public).
- Homebrew cask in the author's tap once public.

### Testing

- Unit tests: meeting-detector state machine (fake process events), transcript merge
  and echo dedupe, Markdown writer, naming-provider mapping, settings.
- Pipeline tests on fixture WAVs (generated with `say` in two voices, English and
  Swedish), checking text and speaker turns loosely.
- Manual check: a real Teams call (phone joins as the second participant).

## Milestones

1. Manual start/stop; both tracks recorded; live transcript window; Markdown file.
2. Built-in meeting detection; notifications; menu-bar indicator.
3. Speaker separation live + final pass; voice library with recognition and manual
   naming (live window and after the meeting); accuracy measured on real meetings;
   learning from reference transcripts (WebVTT).
4. Optional naming providers.
5. Packaging, README, licences, release workflow; open-source when ready.

## Calls made after the builder check (author's calls, correctable)

- **Load budget.** Minimum: M1 with 8 GB. Target during a call on an M1 Pro: under 20 %
  average CPU and under 2 GB extra memory, measured in milestone 1. If two live ASR
  streams plus live diarization don't fit, degrade in this order: longer live delay,
  smaller live model, live diarization off (final pass still separates speakers). The
  final pass waits until no meeting is being recorded.
- **Which mic is "me".** A setting: "system default input" (default) or a chosen device.
  The settings window warns that it should match the mic picked in the meeting app.
- **Speech while muted.** Transcribed anyway: overhear can't reliably see per-app mute
  without app-specific code. Said plainly in the README and first-run screen.
- **Live naming without the voice library.** A name given during the meeting is carried
  into the final pass through that meeting's speaker embeddings, which are kept only
  until the final pass finishes and then deleted. Only the voice library keeps voices
  across meetings.

## Left to the builder

- Container format for audio; chunk sizes; which streaming diarizer (Sortformer vs
  LS-EEND vs pyannote) by measured accuracy on 2–8 speakers.
- Exact detection thresholds.
- UI details of the live window and settings.
- Echo handling beyond the v1 dedupe.
