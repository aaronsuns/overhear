import AVFoundation
import Foundation
import Testing
@testable import OverhearApp
import OverhearASR
import OverhearAudio
import OverhearCore

final class FakeSource: CaptureSource, @unchecked Sendable {
    let buffers: AsyncStream<AVAudioPCMBuffer>
    let restarts: AsyncStream<Void>
    let cont: AsyncStream<AVAudioPCMBuffer>.Continuation
    let restartCont: AsyncStream<Void>.Continuation
    let isSystemWide: Bool
    let log: EventLog?
    var started = false
    init(systemWide: Bool = false, log: EventLog? = nil) {
        isSystemWide = systemWide
        self.log = log
        (buffers, cont) = AsyncStream.makeStream()
        (restarts, restartCont) = AsyncStream.makeStream()
    }
    var failStarts = 0
    func start() throws {
        if failStarts > 0 { failStarts -= 1; throw CaptureError.noInputDevice }
        started = true; log?.add("source")
    }
    var problem: String?
    func stop() { started = false; cont.finish(); restartCont.finish() }
    func sendSecond() {
        let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 48_000)!
        b.frameLength = 48_000
        cont.yield(b)
    }
}

/// Records the order of start events across fakes.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    func take() -> [String] { lock.lock(); defer { items = []; lock.unlock() }; return items }
}

actor FakeTranscriber: Transcriber {
    nonisolated let segments: AsyncStream<Segment>
    private let cont: AsyncStream<Segment>.Continuation
    private let script: [Segment]
    private(set) var fed = 0
    private let log: EventLog?
    init(_ script: [Segment], log: EventLog? = nil) {
        self.script = script
        self.log = log
        (segments, cont) = AsyncStream.makeStream()
    }
    func start(track: Track) async throws {
        log?.add("transcriber")
        for s in script { cont.yield(s) }
    }
    func feed(_ buffer: AVAudioPCMBuffer) async { fed += 1 }
    func emit(_ s: Segment) { cont.yield(s) }
    var failFinish = false
    func setFailFinish() { failFinish = true }
    func finish() async throws {
        // A failing model may throw before ending its stream.
        if failFinish { throw CancellationError() }
        cont.finish()
    }
}

private func tmpDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-mc-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

@MainActor
func make(
    folder: URL = tmpDir(), keepAudioDays: Int = 0, systemWide: Bool = false,
    me: [Segment] = [], others: [Segment] = [], log: EventLog? = nil, clock: Clock? = nil,
    speakersAfterMeeting: Bool = false
) -> (MeetingController, FakeSource, FakeSource, FakeTranscriber, FakeTranscriber, URL) {
    var s = Settings.default
    s.speakersAfterMeeting = speakersAfterMeeting
    s.outputFolder = folder
    s.keepAudioDays = keepAudioDays
    s.audioFolder = folder.appendingPathComponent("recordings", isDirectory: true)
    let meSrc = FakeSource(log: log), othersSrc = FakeSource(systemWide: systemWide, log: log)
    let meT = FakeTranscriber(me, log: log), othersT = FakeTranscriber(others, log: log)
    let c = MeetingController(
        settings: s,
        makeSources: { (me: meSrc, others: othersSrc, app: "Microsoft Teams") },
        makeTranscriber: { track in track == .me ? meT : othersT },
        version: "test",
        now: { @Sendable in clock?.now ?? Date() })
    return (c, meSrc, othersSrc, meT, othersT, folder)
}

func mdFiles(_ dir: URL) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "md" }
}

func audioFiles(_ dir: URL) -> [URL] {
    let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
    return (e?.allObjects as? [URL] ?? []).filter { ["caf", "m4a"].contains($0.pathExtension) }
        .sorted { $0.path < $1.path }
}

@MainActor @Test func startStopWritesFileWithLines() async throws {
    let (c, _, _, _, _, dir) = make(
        me: [Segment(track: .me, start: 1, text: "hello", isFinal: true)],
        others: [Segment(track: .others, start: 3, text: "hi there", isFinal: true)])
    await c.start(title: "Weekly sync")
    guard case .recording = c.state else { Issue.record("not recording: \(c.state) \(c.error ?? "")"); return }
    await c.stop()
    #expect(c.state == .idle)
    let files = mdFiles(dir)
    #expect(files.count == 1)
    let s = try String(contentsOf: files[0], encoding: .utf8)
    #expect(s.contains("status: final"))
    #expect(s.contains("[00:00:01] Me: hello"))
    #expect(s.contains("[00:00:03] Others: hi there"))
    #expect(c.lines.count == 2)
}

@MainActor @Test func stopWithNoSpeechWritesValidFile() async throws {
    let (c, _, _, _, _, dir) = make()
    await c.start(title: nil)
    await c.stop()
    let s = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(s.hasPrefix("---\n"))
    #expect(s.contains("status: final"))
    #expect(!s.contains("] "))
}

@MainActor @Test func audioDeletedWhenKeepingNone() async throws {
    let (c, me, _, _, _, dir) = make(keepAudioDays: 0)
    await c.start(title: "a")
    me.sendSecond()
    await c.stop()
    #expect(audioFiles(dir).isEmpty)
}

@MainActor @Test func keptAudioIsCompressedOutsideTranscriptFolder() async throws {
    let (c, me, others, _, _, dir) = make(keepAudioDays: 30)
    await c.start(title: "b")
    me.sendSecond()
    others.sendSecond()
    await c.stop()
    let files = audioFiles(dir)
    #expect(files.map(\.pathExtension) == ["m4a", "m4a"])
    #expect(files.allSatisfy { $0.deletingLastPathComponent().lastPathComponent == "recordings" })
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("audio").path))
}

@MainActor @Test func audioIsFedToTranscriber() async throws {
    let (c, me, _, meT, _, _) = make()
    await c.start(title: "a")
    me.sendSecond()
    me.sendSecond()
    await c.stop()
    #expect(await meT.fed >= 2)
}

@MainActor @Test func writeFailureSurfacesError() async throws {
    let dir = tmpDir()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
    let (c, me, _, _, _, _) = make(folder: dir)
    await c.start(title: "a")
    #expect(c.state == .idle)
    #expect(c.error != nil)
    #expect(me.started == false)
}

@MainActor @Test func micDeviceChangeRestartsMicCapture() async throws {
    let (c, me, _, meT, _, dir) = make()
    await c.start(title: "a")
    me.restartCont.yield()
    await meT.emit(Segment(track: .me, start: 2, text: "still here", isFinal: true))
    await c.stop()
    guard case .idle = c.state else { Issue.record("state \(c.state)"); return }
    #expect(try String(contentsOf: mdFiles(dir)[0], encoding: .utf8).contains("Me: still here"))
}

@MainActor @Test func systemWideTapNotedInFile() async throws {
    let (c, _, _, _, _, dir) = make(systemWide: true)
    await c.start(title: "a")
    await c.stop()
    #expect(try String(contentsOf: mdFiles(dir)[0], encoding: .utf8).contains(#"app: "system audio""#))
}

@MainActor @Test func titleDefaultsToMeeting() async throws {
    let (c, _, _, _, _, dir) = make()
    await c.start(title: nil)
    await c.stop()
    #expect(mdFiles(dir)[0].lastPathComponent.hasSuffix("-meeting.md"))
}

@MainActor @Test func pendingShownNotWritten() async throws {
    let (c, _, _, _, othersT, dir) = make()
    await c.start(title: "a")
    await othersT.emit(Segment(track: .others, start: 1, text: "half a sen", isFinal: false))
    try await until { c.pending.map(\.text) == ["half a sen"] }
    await c.stop()
    #expect(!(try String(contentsOf: mdFiles(dir)[0], encoding: .utf8).contains("half a sen")))
}

@MainActor @Test func transcribersReadyBeforeCaptureStarts() async throws {
    let log = EventLog()
    let (c, _, _, _, _, _) = make(log: log)
    await c.start(title: "a")
    await c.stop()
    let events = log.take()
    // Models load while nothing is captured, so no audio queues up and both clocks start together.
    #expect(events == ["transcriber", "transcriber", "source", "source"])
}


final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_000_000)
    func advance(minutes: Double) { now += minutes * 60 }
}

@MainActor @Test func quietMeetingStopsItself() async throws {
    let clock = Clock()
    let (c, _, _, _, _, dir) = make(clock: clock)
    await c.start(title: "a")
    clock.advance(minutes: 2)
    await c.checkAutoStop()
    #expect(c.isRecording)
    clock.advance(minutes: 1)
    await c.checkAutoStop()
    #expect(c.state == .idle)
    let s = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(s.contains("status: final"))
    #expect(s.contains("stopped: \"no speech for 3 min\""))
}

@MainActor @Test func speechKeepsRecordingGoing() async throws {
    let clock = Clock()
    let (c, _, _, meT, _, _) = make(clock: clock)
    await c.start(title: "a")
    clock.advance(minutes: 2)
    await meT.emit(Segment(track: .me, start: 120, text: "still here", isFinal: false))
    try await until { c.pending.contains { $0.text == "still here" } || c.lines.contains { $0.text == "still here" } }
    clock.advance(minutes: 2)
    await c.checkAutoStop()
    #expect(c.isRecording)
    await c.stop()
}

@MainActor @Test func longMeetingStopsAtLimit() async throws {
    let clock = Clock()
    let (c, _, _, meT, _, dir) = make(clock: clock)
    await c.start(title: "a")
    for m in stride(from: 10.0, through: 240, by: 10) {
        clock.advance(minutes: 10)
        let text = "talk \(Int(m))"
        await meT.emit(Segment(track: .me, start: m * 60, text: text, isFinal: false))
        try await until { c.pending.contains { $0.text == text } || c.lines.contains { $0.text == text } }
        if m < 240 { await c.checkAutoStop(); #expect(c.isRecording) }
    }
    await c.checkAutoStop()
    #expect(c.state == .idle)
    let s = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(s.contains("stopped: \"reached the 4 h limit\""))
}

/// Waits, up to `seconds`, for the controller to have seen something.
@MainActor func until(seconds: Double = 2, _ done: () -> Bool) async throws {
    for _ in 0..<Int(seconds * 100) where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
    #expect(done())
}

@MainActor @Test func stopFinishesEvenWhenATranscriberFails() async throws {
    let (c, _, _, meT, _, dir) = make()
    await c.start(title: "a")
    await meT.setFailFinish()
    Task { await c.stop() }
    try await until(seconds: 2) { c.state == .idle }
    #expect(try String(contentsOf: mdFiles(dir)[0], encoding: .utf8).contains("status: final"))
}

@MainActor @Test func stopFromACancelledTaskStillFinishes() async throws {
    let (c, _, _, _, _, dir) = make(me: [Segment(track: .me, start: 1, text: "hello", isFinal: true)])
    await c.start(title: "a")
    let t = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        await c.stop()
    }
    await t.value
    #expect(c.state == .idle)
    let s = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(s.contains("status: final") && s.contains("Me: hello"))
}

@MainActor @Test func secondStopWaitsForTheFirst() async throws {
    let (c, _, _, _, _, dir) = make()
    await c.start(title: "a")
    async let first: Void = c.stop()
    async let second: Void = c.stop()
    _ = await (first, second)
    #expect(c.state == .idle)
    #expect(try String(contentsOf: mdFiles(dir)[0], encoding: .utf8).contains("status: final"))
}

@MainActor @Test func captureProblemIsShown() async throws {
    let (c, me, _, _, _, _) = make()
    await c.start(title: "a")
    me.problem = "The microphone stopped"
    c.refreshProblems()
    #expect(c.problem == "The microphone stopped")
    me.problem = nil
    c.refreshProblems()
    #expect(c.problem == nil)
    await c.stop()
}

@MainActor @Test func lateLineIsPlacedInTimeOrder() async throws {
    let clock = Clock()
    let (c, _, _, meT, othersT, dir) = make(clock: clock)
    await c.start(title: "a")
    // Others' lines from 30 s and 48 s are written; then my line from 24 s arrives very late.
    clock.advance(minutes: 0.9)
    await othersT.emit(Segment(track: .others, start: 30, text: "hello in the meeting", isFinal: true))
    await othersT.emit(Segment(track: .others, start: 48, text: "check your settings", isFinal: true))
    try await until { clock.advance(minutes: 0.01); c.tick(); return c.lines.count == 2 }
    await meT.emit(Segment(track: .me, start: 24, text: "what is the quality", isFinal: true))
    try await until { clock.advance(minutes: 0.01); c.tick(); return c.lines.count == 3 }
    #expect(c.lines.map(\.start) == [24, 30, 48])
    await c.stop()
    let body = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8).components(separatedBy: "---\n").last!
    #expect(body.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").filter { !$0.isEmpty }.map { String($0.prefix(10)) }
            == ["[00:00:24]", "[00:00:30]", "[00:00:48]"])
}

// MARK: - Handing over to the final pass

@MainActor @Test func stopMarksProcessingAndCallsOnFinished() async throws {
    let (c, meSrc, _, _, _, dir) = make(keepAudioDays: 0, speakersAfterMeeting: true)
    var finished: [URL] = []
    c.onFinished = { finished.append($0) }
    await c.start(title: "Sync")
    meSrc.sendSecond()
    try await Task.sleep(nanoseconds: 200_000_000)
    await c.stop()
    let md = try #require(mdFiles(dir).first)
    #expect(finished.map(\.lastPathComponent) == [md.lastPathComponent])
    #expect(MeetingFile.status(of: md) == .processing)
    // Audio stays for the final pass, which deletes it when no audio is kept.
    #expect(!audioFiles(dir).isEmpty)
}

@MainActor @Test func withoutFinalPassStatusIsFinalAndNoHandOver() async throws {
    let (c, _, _, _, _, dir) = make(speakersAfterMeeting: false)
    var finished: [URL] = []
    c.onFinished = { finished.append($0) }
    await c.start(title: "Sync")
    await c.stop()
    #expect(finished.isEmpty)
    #expect(MeetingFile.status(of: try #require(mdFiles(dir).first)) == .final)
}

@MainActor @Test func discardDoesNotCallOnFinished() async throws {
    let (c, _, _, _, _, _) = make(speakersAfterMeeting: true)
    var finished: [URL] = []
    c.onFinished = { finished.append($0) }
    await c.start(title: "Sync")
    await c.discard()
    #expect(finished.isEmpty)
}

// MARK: - Live speaker labels

actor FakeTracker: SpeakerTracking {
    private let atFinish: [LiveSpeakerEvent]
    private let slowFinish: Bool
    private(set) var fed = 0
    private(set) var feeds = 0
    /// Events to return from the next feeds, one batch per feed.
    private var script: [[LiveSpeakerEvent]] = []
    init(atFinish: [LiveSpeakerEvent], slowFinish: Bool = false) {
        self.atFinish = atFinish
        self.slowFinish = slowFinish
    }
    func then(_ events: [LiveSpeakerEvent]) { script.append(events) }
    func feed(_ samples: [Float]) async -> [LiveSpeakerEvent] {
        fed += samples.count
        feeds += 1
        return script.isEmpty ? [] : script.removeFirst()
    }
    func finish() async -> [LiveSpeakerEvent] {
        if slowFinish { try? await Task.sleep(nanoseconds: 60_000_000_000) }
        return atFinish
    }
}

@MainActor
private func liveMake(tracker: MeetingController.MakeSpeakerTracker?, live: Bool = true,
                      others: [Segment], finishLimit: Double = 5, clock: Clock? = nil,
                      othersT: FakeTranscriber? = nil) -> (MeetingController, FakeSource, URL) {
    let dir = tmpDir()
    var s = Settings.default
    s.speakersAfterMeeting = false
    s.speakersLive = live
    s.outputFolder = dir
    s.keepAudioDays = 0
    s.audioFolder = dir.appendingPathComponent("recordings", isDirectory: true)
    let meSrc = FakeSource(), othersSrc = FakeSource()
    let meT = FakeTranscriber([]), othersT = othersT ?? FakeTranscriber(others)
    let c = MeetingController(
        settings: s,
        makeSources: { (me: meSrc, others: othersSrc, app: "Microsoft Teams") },
        makeTranscriber: { track in track == .me ? meT : othersT },
        makeSpeakerTracker: tracker,
        trackerFinishLimit: finishLimit,
        version: "test",
        now: { @Sendable in clock?.now ?? Date() })
    return (c, othersSrc, dir)
}

private let twoVoices: [LiveSpeakerEvent] = [
    .turns([SpeakerTurn(start: 0, end: 5, speaker: "0"), SpeakerTurn(start: 5, end: 10, speaker: "1"),
            SpeakerTurn(start: 10, end: 15, speaker: "2")]),
    .named(slot: "1", name: "Anna"),
]
private let threeLines = [
    Segment(track: .others, start: 1, end: 3, text: "First.", isFinal: true),
    Segment(track: .others, start: 6, end: 8, text: "Second.", isFinal: true),
    Segment(track: .others, start: 11, end: 13, text: "Third.", isFinal: true),
]

@MainActor @Test func linesLabelledBySpeaker() async throws {
    let tracker = FakeTracker(atFinish: twoVoices)
    let (c, others, dir) = liveMake(tracker: { _ in tracker }, others: threeLines)
    await c.start(title: "a")
    others.sendSecond()
    await c.stop()
    #expect(c.lines.map(\.speaker) == ["Speaker 1", "Anna", "Speaker 2"])
    let text = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(text.contains("[00:00:06] Anna: Second."))
    #expect(text.contains("speakers: [\"Me\", \"Speaker 1\", \"Anna\", \"Speaker 2\"]"))
    let fed = await tracker.fed
    #expect((16_000...16_100).contains(fed), "fed \(fed)")   // the others audio at 16 kHz, as written
}

@MainActor @Test func trackerFailureKeepsOthers() async throws {
    struct Boom: Error {}
    let (c, others, _) = liveMake(tracker: { _ in throw Boom() }, others: threeLines)
    await c.start(title: "a")
    others.sendSecond()
    await c.stop()
    #expect(c.lines.map(\.speaker) == ["Others", "Others", "Others"])
    #expect(c.error == nil)
}

@MainActor @Test func liveOffKeepsOthers() async throws {
    let made = Calls0()
    let (c, others, _) = liveMake(tracker: { _ in made.hit(); return FakeTracker(atFinish: twoVoices) }, live: false,
                                  others: threeLines)
    await c.start(title: "a")
    others.sendSecond()
    await c.stop()
    #expect(c.lines.map(\.speaker) == ["Others", "Others", "Others"])
    #expect(made.count == 0)
}

@MainActor @Test func slowTrackerDoesNotHoldStop() async throws {
    let (c, others, _) = liveMake(tracker: { _ in FakeTracker(atFinish: twoVoices, slowFinish: true) },
                                  others: threeLines, finishLimit: 0.3)
    await c.start(title: "a")
    others.sendSecond()
    let t0 = Date()
    await c.stop()
    #expect(Date().timeIntervalSince(t0) < 5)
    #expect(c.state == .idle)
    #expect(c.lines.map(\.speaker) == ["Others", "Others", "Others"])
}

final class Calls0: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func hit() { lock.lock(); n += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
}

/// Waits (up to 5 s) for a condition another task makes true.
@MainActor
private func eventually(_ condition: () async -> Bool) async {
    for _ in 0..<500 {
        if await condition() { return }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    Issue.record("condition not met within 5 s")
}

@MainActor @Test func nameAppliesToEarlierAndLaterLines() async throws {
    let clock = Clock()
    let tracker = FakeTracker(atFinish: [])
    await tracker.then([.turns([SpeakerTurn(start: 0, end: 20, speaker: "0")])])
    let othersT = FakeTranscriber([])
    let (c, others, dir) = liveMake(tracker: { _ in tracker }, others: [], clock: clock, othersT: othersT)
    await c.start(title: "a")
    others.sendSecond()
    await eventually { await tracker.feeds >= 1 }
    try await Task.sleep(nanoseconds: 50_000_000)   // the events reach the main actor
    await othersT.emit(Segment(track: .others, start: 1, end: 3, text: "Before.", isFinal: true))
    try await Task.sleep(nanoseconds: 100_000_000)   // the line reaches the controller
    clock.now += 10
    await eventually { c.tick(); return c.lines.count == 1 }
    #expect(c.lines.last?.speaker == "Speaker 1")      // labelled live, while recording

    await tracker.then([.named(slot: "0", name: "Anna")])
    others.sendSecond()
    await eventually { await tracker.feeds >= 2 }
    try await Task.sleep(nanoseconds: 50_000_000)
    await othersT.emit(Segment(track: .others, start: 12, end: 14, text: "After.", isFinal: true))
    try await Task.sleep(nanoseconds: 100_000_000)
    clock.now += 10
    await eventually { c.tick(); return c.lines.count == 2 }
    #expect(c.lines.map(\.speaker) == ["Anna", "Anna"])   // the earlier line is renamed
    await c.stop()
    let text = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(text.contains("Anna: Before."))
    #expect(text.contains("Anna: After."))
}

@MainActor @Test func lateEventsOfAnOldTrackerAreIgnored() async throws {
    // Meeting A's tracker answers after A was stopped; meeting B (live labels on, its own
    // tracker silent) must not get A's turns.
    let dir = tmpDir()
    var settings = Settings.default
    settings.speakersAfterMeeting = false
    settings.outputFolder = dir
    settings.audioFolder = dir.appendingPathComponent("recordings", isDirectory: true)
    let made = Calls0()
    let sources = Locked2<[FakeSource]>([])
    let c = MeetingController(
        settings: settings,
        makeSources: {
            let o = FakeSource()
            sources.update { $0.append(o) }
            return (me: FakeSource(), others: o, app: "Microsoft Teams")
        },
        makeTranscriber: { track in
            FakeTranscriber(track == .others ? [Segment(track: .others, start: 1, end: 3, text: "Hi.", isFinal: true)] : [])
        },
        makeSpeakerTracker: { _ in
            made.hit()
            return made.count == 1 ? LateTracker() : FakeTracker(atFinish: [])
        },
        trackerFinishLimit: 0.2,
        version: "test")
    await c.start(title: "a")
    sources.value.last?.sendSecond()
    await c.stop()
    await c.start(title: "b")
    sources.value.last?.sendSecond()
    try await Task.sleep(nanoseconds: 1_300_000_000)   // A's tracker answers meanwhile
    await c.stop()
    #expect(made.count == 2)
    #expect(c.lines.map(\.speaker) == ["Others"])
}

final class Locked2<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    func update(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

/// Answers `finish` a second later, whatever happens to its task.
actor LateTracker: SpeakerTracking {
    func feed(_ samples: [Float]) async -> [LiveSpeakerEvent] { [] }
    func finish() async -> [LiveSpeakerEvent] {
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { k.resume() }
        }
        return [.turns([SpeakerTurn(start: 0, end: 100, speaker: "0")])]
    }
}

@Test func trackerFeedGivesUpWhenTooMuchWaits() async {
    let feed = TrackerFeed(limitSamples: 1_000)
    feed.send([Float](repeating: 0, count: 600))
    feed.send([Float](repeating: 0, count: 600))   // over the limit: the tracker is given up
    feed.send([Float](repeating: 0, count: 10))
    var got: [Int] = []
    for await s in feed.stream { got.append(s.count) }
    #expect(got == [600])
    #expect(feed.gaveUp)
}

@Test func trackerFeedCountsWhatWasTaken() async {
    let feed = TrackerFeed(limitSamples: 1_000)
    var it = feed.stream.makeAsyncIterator()
    for _ in 0..<5 {
        feed.send([Float](repeating: 0, count: 600))
        let s = await it.next()
        feed.took(s?.count ?? 0)
    }
    #expect(!feed.gaveUp)
}
