# Milestone 3c: Live Speaker Labels Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** While a meeting is recorded, the others' lines say who spoke: `Speaker 1`, `Speaker 2`… instead of `Others`, and the name of a voice from the voice library once it has been heard long enough.

**Architecture:** The others track's 16 kHz audio (the same buffers the live transcriber gets) also goes to a `LiveSpeakerTracker` actor. It runs FluidAudio's streaming Sortformer (`efficientV2_1`, about 2.6 s behind, 4 speaker slots) and emits finished turns per slot. It keeps the last 3 minutes of audio; every 20 s of audio it embeds each slot's longest recent speech with the offline diarizer's span embedder (the same embedding space as the voice library) and emits a name for a slot that matches a named voice. The controller keeps the turns and names in a `LiveSpeakers` value; when a held others line is flushed (3 s or more after it arrived, so its turns are known), it takes the label of the slot heard most during the line. The after-the-meeting pass still rewrites everything.

**Tech Stack:** Swift 6, FluidAudio 0.18.7 (`SortformerDiarizer`, `OfflineDiarizerManager.embedSpans`), Swift Testing.

**Spec:** none written; agreed order in conversation: step 3 of milestone 3, "live speaker labels during the meeting".

## Global Constraints

- Measured on the M1 Pro: `efficientV2_1` runs 20.4 s of audio in 0.6 s (under 3 % of real time) and separates the two-voice fixture correctly; `default`/`balancedV2_1` took 3.6 s (too heavy). Use `.efficientV2_1`.
- Models are stored under `~/Library/Application Support/overhear/models/sortformer` (Sortformer, NVIDIA Open Model License) and the existing `speaker-diarization` folder (span embedder).
- Live labelling never delays capture or the live transcript: the tracker is fed through its own queue, a slow or failed tracker leaves lines as `Others`.
- The span embedder is loaded only when the voice library has at least one voice.
- Setting `speakersLive: Bool = true` (Settings: "Label speakers during the meeting").
- A line is labelled by the slot with the most overlap in `[start, end]`; no overlap → the nearest turn within 1 s; else `Others`.
- `Speaker N` numbers follow the order in which slots first label a line, so they never skip.

## Review Focus

1. The tracker fails to load (no network on first use): recording goes on, lines stay `Others`, no error banner.
2. A name arrives for a slot after some of its lines were written: later lines use the name; earlier ones keep `Speaker N` (the final pass fixes them).
3. Two slots matched to the same name, or a name equal to `myName`: the tracker never emits either (match is unique per meeting; myName is skipped).
4. Meeting longer than the audio ring: naming uses only turns still in the ring.
5. Stop while the tracker is still processing: finishing the transcript doesn't wait on it for long, and nothing it emits after the stop touches the next meeting.

---

### Task 1: Segment end and `LiveSpeakers` (Core)

- `Segment` gets `end: TimeInterval?` (default nil); `SentenceBuilder.Sentence` gets `end`, and Nemotron's final segments carry it.
- `struct LiveSpeakers`: `add(_ turns: [SpeakerTurn])`, `name(slot:as:)`, `label(start:end:) -> String?` (mutating: numbers a slot the first time it labels a line).
- `Transcript.flush(now:label:)` with `label: ((start, end) -> String?)? = nil`; an others line takes `label(start, end ?? arrival) ?? othersName`.

Tests: labelPicksMostOverlap, labelNearestWithinOneSecond, labelNoneFarAway, numbersFollowFirstLabel, namedSlotUsesName, transcriptLabelsOthersLines, transcriptKeepsOthersWithoutLabel, sentenceEndCarried.

### Task 2: `LiveSpeakerTracker` (ASR)

- `actor LiveSpeakerTracker`: `init(library: VoiceLibrary, myName: String)`, `load() async throws`, `feed(_ samples: [Float]) async -> [LiveSpeakerEvent]`, `finish() async -> [LiveSpeakerEvent]`.
- `enum LiveSpeakerEvent: Sendable, Equatable { case turns([SpeakerTurn]); case named(slot: String, name: String) }` (Core).
- Naming: every 20 s of audio, for each slot with ≥ 4 s of speech in the ring and no name yet, embed up to 15 s of its longest turns (spans ≥ 1 s) and average; `library.match` over all unnamed slots at once, skipping names already given and `myName`.
- Probe `live-speakers <file> [--library voices.json]` prints the events.

Tests (model-gated): twoVoicesGiveTwoSlots (streamed in 0.1 s pieces), namedVoiceNamedLive (library with Daniel from en-long).

### Task 3: Controller wiring and setting

- `MeetingController` init takes `makeSpeakerTracker: (() async throws -> any SpeakerTracking)?`; `protocol SpeakerTracking: Sendable { func feed(_ samples: [Float]) async -> [LiveSpeakerEvent]; func finish() async -> [LiveSpeakerEvent] }`.
- The others pump also yields its buffers to the tracker's queue; events go to `LiveSpeakers` on the main actor; `tick` flushes with the label.
- On stop, the tracker gets `finish()` with a 5 s limit before the last flush.
- `Settings.speakersLive`; toggle in Settings; README.

Tests (fake tracker): linesLabelledBySpeaker, nameAppliesToLaterLines, trackerFailureKeepsOthers, liveOffKeepsOthers.
