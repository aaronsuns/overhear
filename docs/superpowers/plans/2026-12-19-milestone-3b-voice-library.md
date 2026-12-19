# Milestone 3b: Voice Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** A voice named once ("Speaker 2 is Anna") is recognised in later meetings, so the after-the-meeting pass writes "Anna" instead of "Speaker N".

**Architecture:** The offline diarizer already computes one voice embedding per speaker (`DiarizationResult.speakerDatabase`, 256 floats). The final pass keeps them per meeting in a small sidecar file, matches them against a library of named voices (cosine distance), and labels matched speakers by name. A "Name speakers" window lets the user name the speakers of a recent meeting: the transcript is relabelled and the voices are added to the library.

**Tech Stack:** Swift 6, SwiftUI, FluidAudio 0.18.7 offline diarizer, Swift Testing.

**Spec:** none written; the design is this plan's header, agreed in conversation ("voice library, so a named voice is recognised in later meetings"; Aaron: "continue do it … why wait?").

## Global Constraints

- Everything stays on the Mac: the library is `~/Library/Application Support/overhear/voices.json`, per-meeting voices `~/Library/Application Support/overhear/voices/<stem>.json`.
- A match needs cosine distance < 0.4 (measured on built-in voices: same voice 0.04–0.11, different voices ≥ 0.46); each name is used at most once per meeting, closest pairs first.
- A name keeps at most 10 samples (oldest dropped); the distance to a name is the smallest over its samples.
- My own track keeps `myName`; only the others track is matched.
- Speaker names may not be empty or contain ":" or a newline (they end a transcript line's speaker field).
- Tests: `scripts/test.sh`; model tests only with `OVERHEAR_MODEL_TESTS=1`.

## Review Focus

1. Renaming a speaker to a name another speaker in the same meeting already has (the diarizer split one person in two): both lines get the name, the `speakers:` list holds it once, both voices are learned.
2. Renaming the same meeting twice (Anna → Anne): the sample learned from that meeting moves, it is not kept under both names.
3. A transcript edited by hand after the pass (lines added, text changed): only the speaker field of `[hh:mm:ss] name: ` lines changes; other text is untouched; a speaker label that appears inside text is not replaced.
4. A library file that is missing or corrupt: no names, nothing crashes; saving writes a fresh one.
5. A meeting whose sidecar has no voices (no others speech, or the pass gave up): no "Name speakers" entry for it.

---

### Task 1: Voice library and meeting voices (Core)

**Files:** Create `Sources/OverhearCore/VoiceLibrary.swift`, `Tests/OverhearCoreTests/VoiceLibraryTests.swift`.

**Produces:**
- `struct VoiceLibrary: Codable, Equatable, Sendable { var voices: [Voice] }`, `struct Voice: Codable, Equatable, Sendable { var name: String; var samples: [Sample] }`, `struct Sample { var source: String; var embedding: [Float] }` (`source` = "`<stem>/<label>`").
- `static let matchDistance: Float = 0.4`, `static let maxSamples = 10`, `static func distance(_:_:) -> Float` (cosine).
- `func match(_ voices: [String: [Float]]) -> [String: String]` (voice id → name).
- `mutating func learn(name:source:embedding:)`: removes `source` from every voice first, then appends (cap 10); drops voices left with no samples.
- `mutating func forget(_ name:)`.
- `static func load(from:) -> VoiceLibrary` (missing/corrupt → empty), `func save(to:) throws` (atomic), `static var defaultURL`, `static var meetingsFolder`.
- `enum MeetingVoices { static func url(for transcript: URL, in folder: URL) -> URL; static func load(_ url: URL) -> [String: [Float]]; static func save(_ v: [String: [Float]], to: URL) throws }`.
- `static func isValidName(_:) -> Bool`.

Tests: matchPicksClosestUnderThreshold, matchIgnoresFarVoices, matchUsesEachNameOnce, learnCapsSamples, learnSameSourceMoves, learnDropsEmptyVoice, forgetRemoves, loadMissingOrCorruptIsEmpty, saveLoadRoundTrip, meetingVoicesRoundTrip, nameValidation.

### Task 2: Known names in the final transcript

**Files:** Modify `Sources/OverhearCore/FinalTranscript.swift`, tests in `FinalTranscriptTests.swift`.

`build(me:others:turns:myName:known: [String: String] = [:])` returns `(lines, speakers, voiceIDs: [String: String])` (label → diarizer id). A known id is labelled by its name; unknown ids are numbered Speaker 1, 2… among the unknown ones only.

Tests: knownVoiceLabelledByName, unknownNumberedAmongUnknownOnly, voiceIDsMapLabels.

### Task 3: Rename speakers in a meeting file

**Files:** Modify `Sources/OverhearCore/MeetingFile.swift`, tests in `MeetingFileTests.swift`.

`static func renameSpeakers(url:, _ renames: [String: String]) throws`: in body lines matching `^\[\d\d:\d\d:\d\d\] <old>: `, replaces the speaker; in front matter `speakers:` maps each entry and drops repeats (order kept). Other text untouched. Also `static func lines(of url:) -> [TranscriptLine]` (parse the body; used for samples in the window).

Tests: renameChangesOnlySpeakerField, renameMergesIntoExistingName, renameKeepsHandEditedText, linesParsesBody.

### Task 4: Wire it into the pass and the queue

**Files:** Modify `FinalPass.swift`, `FinalPassQueue.swift`, `AppModel.swift`, `overhear-probe/main.swift`; tests `FinalPassQueueTests.swift`, `FinalPassTests.swift`.

- `FinalPass.run(me:others:myName:library:) -> FinalResult` where `public struct FinalResult: Sendable { lines; speakers; voices: [String: [Float]] /* label → embedding */ }` (in Core, so the queue's `Process` type uses it).
- The queue writes `voices` to `MeetingVoices.url(for:in: voicesFolder)` on success with lines (init param `voicesFolder`, default `VoiceLibrary.meetingsFolder`).
- AppModel loads the library from disk at each run.
- Probe `final` takes `--library <path>`.

Tests: queue writesMeetingVoices; model test namedVoiceRecognised (learn Daniel from en-long, then the two-voice fixture labels him "Daniel" and the other "Speaker 1").

### Task 5: Name speakers window, settings, docs

**Files:** Create `Sources/OverhearApp/NameSpeakersView.swift`; modify `MenuView.swift`, `OverhearMain.swift`, `SettingsView.swift`, `README.md`.

- Menu "Name speakers…" when a meeting from the last 30 days has a sidecar with voices.
- Window: meeting picker (newest first), a row per voice label: two sample lines of theirs, a play button for 6 s of the others audio at their first line (when the audio is kept), a name field prefilled with the label unless it is "Speaker N". Save renames the file, learns each named voice, rewrites the sidecar with the new labels.
- Settings: "Voices" section listing names with sample count and a Remove button.
- README: how naming works; voices stay on the Mac; how to forget one.
