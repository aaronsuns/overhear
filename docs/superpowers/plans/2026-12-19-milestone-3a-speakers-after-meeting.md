# Milestone 3, step 1: speakers after the meeting — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** After each recording, a second pass transcribes both tracks again with Parakeet and splits the other side into Speaker 1, Speaker 2, …, replacing the live transcript in the file.

**Architecture:** A pure builder in OverhearCore turns timed words and speaker turns into transcript lines. A `FinalPass` in OverhearASR runs Parakeet TDT v3 (batch) on each track file and FluidAudio's offline diarizer (pyannote community-1, VBx) on the others track. A `FinalPassQueue` in OverhearApp runs it after a recording stops, one at a time, never while recording, and picks up unfinished files at launch. `overhear-probe final` runs the same pass on saved recordings for measuring.

**Tech Stack:** Swift 6, SwiftPM, FluidAudio 0.18.7 (`AsrManager`, `OfflineDiarizerManager`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-18-overhear-design.md` (Final pass; Milestones item 3). Order agreed with Aaron 2026-12-19: (1) speakers after the meeting, (2) voice library, (3) live speakers.

## Global Constraints

- Everything on the Mac; models downloaded at runtime into `~/Library/Application Support/overhear/models`.
- Diarizer models: `FluidInference/speaker-diarization-coreml` (pyannote community-1), CC-BY-4.0 → credit in NOTICE.
- The final pass waits until no meeting is being recorded and runs at background priority.
- Both track files start at capture start (gaps are filled with silence), so file time = meeting time.
- Output line format stays `[hh:mm:ss] Name: text`; my lines use `settings.myName`; others become `Speaker N`, numbered by first appearance.
- Front matter `status`: `live` while recording, `processing` until the pass finishes, then `final`.
- If the pass fails, the live transcript stays, with `status: final` and a `final_pass_error` field.
- Discarded recordings are never processed; a file deleted while queued is skipped and never recreated.
- `keepAudioDays == 0`: audio is deleted after the pass, not before.

## Review Focus

1. A recording discarded ("Don't keep this one") while its pass is queued or running → no file comes back.
2. App quits during the pass → at the next launch the file (still `processing`) is processed again, if its audio exists; if not, it becomes `final` with the live lines.
3. A new meeting starts while the pass runs → recording starts at once; the pass is not on the capture path (it can keep running, at background priority).
4. Others track silent (a call where nobody else spoke) or missing → my lines only, no "Speaker" entries, no crash.
5. Long recordings (1–4 h) → disk-backed transcription; token times keep increasing across chunks.

---

### Task 1: Lines from timed words and speaker turns

**Files:** Create `Sources/OverhearCore/FinalTranscript.swift`; Test `Tests/OverhearCoreTests/FinalTranscriptTests.swift`

**Interfaces — Produces:**
- `public struct TimedWord: Equatable, Sendable { start, end: TimeInterval; text: String }`
- `public struct SpeakerTurn: Equatable, Sendable { start, end: TimeInterval; speaker: String }` (speaker = the diarizer's id)
- `public enum FinalTranscript { static func words(fromTokens: [(token: String, start: TimeInterval, end: TimeInterval)]) -> [TimedWord]; static func build(me: [TimedWord], others: [TimedWord], turns: [SpeakerTurn], myName: String) -> (lines: [TranscriptLine], speakers: [String]) }`

Rules: a token starting with `▁` (or the first token) starts a new word; other tokens join the current word. Each others word goes to the turn that overlaps it most; with no overlap, the nearest turn within 1 s, else the previous word's speaker (first word: the first turn's speaker, or "Speaker 1" when there are no turns). A line breaks on a speaker change, or after a word ending in `.?!` followed by a pause ≥ 1.2 s, or when a line passes 30 s. Speakers are renamed `Speaker 1…N` by first appearance. Me lines are cut by the same sentence rule. Echo: a me line that `EchoDeduper.isEcho` matches against others lines is dropped. Result sorted by start (me before others on ties); `speakers` = `[myName]` if any me line, then the Speaker names in order.

- [ ] Tests (RED): `wordsJoinPieces` (`▁re`,`cord`,`ing` → "recording"); `othersSplitBySpeaker` (two turns → two lines "Speaker 1", "Speaker 2"); `speakersNumberedByFirstAppearance` (diarizer ids "S3" then "S0" → Speaker 1, Speaker 2); `sentencePauseBreaksLine`; `longLineCapped30s`; `wordWithoutTurnFollowsPrevious`; `noTurnsMeansSpeaker1`; `echoOfOthersDropped`; `mergedInTimeOrder`; `emptyInputsGiveNoLines`.
- [ ] Run `scripts/test.sh --filter FinalTranscript` → FAIL (no type). Implement. → PASS. Commit `feat: build final transcript lines from words and speaker turns`.

### Task 2: Rewriting a finished file

**Files:** Modify `Sources/OverhearCore/MeetingFile.swift`; Test `Tests/OverhearCoreTests/MeetingFileTests.swift`

**Interfaces — Produces:**
- `MeetingInfo.Status` gains `processing`.
- `MeetingFile.status(of url: URL) -> MeetingInfo.Status?` (reads the front matter's `status:` line).
- `MeetingFile.rewrite(url: URL, lines: [TranscriptLine]?, set fields: [String: String]) throws` — replaces each named front-matter field's value (adds it before the closing `---` if absent), replaces the body with `lines` (sorted, blank line between) when `lines` is non-nil, writes atomically; throws `CocoaError(.fileNoSuchFile)` and writes nothing if the file is gone.
- `MeetingFile.yamlList(_:)` and `yamlString(_:)` public helpers (the existing `q`/`list`).

- [ ] Tests (RED): `statusReadsProcessing`; `rewriteReplacesFieldsAndBody`; `rewriteAddsMissingField`; `rewriteKeepsBodyWhenLinesNil`; `rewriteOfDeletedFileThrowsAndCreatesNothing`.
- [ ] FAIL → implement → PASS. Commit `feat: rewrite a meeting file's fields and lines`.

### Task 3: The final pass with models

**Files:** Create `Sources/OverhearASR/FinalPass.swift`; modify `Sources/OverhearASR/ModelStore.swift`, `scripts/make-fixtures.sh` (+ `Tests/Fixtures/en-two-voices.wav`: Daniel and Samantha alternating, four turns), `Sources/overhear-probe/main.swift`; Test `Tests/OverhearASRTests/FinalPassTests.swift` (gated by `OVERHEAR_MODEL_TESTS=1` like the others).

**Interfaces — Produces:**
- `ModelStore.diarizerFolder: URL` (`models/speaker-diarization`).
- `public actor FinalPass { init(); func load() async throws; func run(me: URL?, others: URL?, myName: String) async throws -> (lines: [TranscriptLine], speakers: [String]) }` — missing or unreadable-as-empty files count as no words; uses `AsrManager` with Parakeet v3 (`transcribe(url, decoderState:)`, fresh `TdtDecoderState` per file) and `OfflineDiarizerManager(config: .default)` with `prepareModels(directory: ModelStore.diarizerFolder)`; feeds `FinalTranscript`.
- probe: `overhear-probe final <me-file|-> <others-file|-> [myName]` prints the lines, the speaker count and the seconds each stage took.

- [ ] Test (RED, model-gated): `twoVoicesGiveTwoSpeakers` — others = en-two-voices.wav, me = nil → ≥ 2 lines, exactly 2 distinct speakers, text contains "release". `meOnly` — me = en-two-sentences.wav, others = nil → speakers == ["Me"].
- [ ] Implement → PASS with `OVERHEAR_MODEL_TESTS=1 scripts/test.sh --filter FinalPass`. Commit `feat: final pass with Parakeet and offline speaker separation`.

### Task 4: Running it after each recording

**Files:** Create `Sources/OverhearApp/FinalPassQueue.swift`; modify `MeetingController.swift` (status `processing` on stop, defer audio deletion to the queue, `onFinished` callback with the transcript URL and audio URLs), `AppModel.swift` (own the queue, scan at launch), `MenuView.swift` (one line: "Finding speakers in <file>…"), `Settings.swift` (`speakersAfterMeeting: Bool = true`), `SettingsView.swift`; Test `Tests/OverhearAppTests/FinalPassQueueTests.swift`.

**Interfaces — Produces:**
- `@MainActor final class FinalPassQueue: ObservableObject { init(settings: () -> Settings, isRecording: () -> Bool, process: (URL, URL?, URL?) async throws -> (lines, speakers)); func enqueue(_ transcript: URL); func resumeUnfinished(in folder: URL); @Published current: URL? }`. It resolves audio as `<audioFolder>/<stem>-{me,others}.{m4a,caf}`; waits (polls 5 s) while recording; skips a missing transcript; on success rewrites with lines + `status: final`, `speakers`, `model: "parakeet-tdt-0.6b-v3"`; on failure rewrites only `status: final` + `final_pass_error`; deletes the audio afterwards when `keepAudioDays == 0`; never throws.
- `MeetingController.onFinished: ((URL) -> Void)?`, called after compression, not for discarded recordings. When `speakersAfterMeeting` is on, the controller writes `status: processing` and leaves the audio for the queue.

- [ ] Tests (RED, fake `process`): `processesAfterRecordingEnds` (isRecording true → nothing until false); `rewritesWithSpeakersAndFinal`; `failureKeepsLiveLinesAndMarksError`; `deletedTranscriptIsSkipped`; `transcriptDeletedDuringPassStaysDeleted`; `resumesProcessingFilesAtLaunch`; `resumeWithoutAudioMarksFinal`; `deletesAudioWhenKeepDaysZero`; and in MeetingControllerTests `stopMarksProcessingAndCallsOnFinished`, `discardDoesNotCallOnFinished`.
- [ ] FAIL → implement → full suite PASS. Commit `feat: find speakers after each recording`.

### Task 5: Docs, licences, measurement

- [ ] NOTICE: pyannote community-1 / FluidInference speaker-diarization-coreml, CC-BY-4.0. README: "Speakers" section (others become Speaker 1, 2… a minute or so after the meeting; the setting). Commit `docs: speakers after the meeting`.
- [ ] Measure: `overhear-probe final` on the saved recordings (the 2026-12-18-2317 one first), note in the ledger: stage times, speaker count, whether lines look right.
