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
    func start() throws { started = true; log?.add("source") }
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
    func start(track: Track, meetingStart: Date) async throws {
        log?.add("transcriber")
        for s in script { cont.yield(s) }
    }
    func feed(_ buffer: AVAudioPCMBuffer) async { fed += 1 }
    func emit(_ s: Segment) { cont.yield(s) }
    func finish() async throws { cont.finish() }
}

private func tmpDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-mc-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

@MainActor
private func make(
    folder: URL = tmpDir(), keepAudioDays: Int = 0, systemWide: Bool = false,
    me: [Segment] = [], others: [Segment] = [], log: EventLog? = nil, clock: Clock? = nil
) -> (MeetingController, FakeSource, FakeSource, FakeTranscriber, FakeTranscriber, URL) {
    var s = Settings.default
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
        now: clock.map { c in { c.now } } ?? Date.init)
    return (c, meSrc, othersSrc, meT, othersT, folder)
}

private func mdFiles(_ dir: URL) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "md" }
}

private func audioFiles(_ dir: URL) -> [URL] {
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
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(c.pending.map(\.text) == ["half a sen"])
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
    clock.advance(minutes: 14)
    await c.checkAutoStop()
    #expect(c.isRecording)
    clock.advance(minutes: 1)
    await c.checkAutoStop()
    #expect(c.state == .idle)
    let s = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(s.contains("status: final"))
    #expect(s.contains("stopped: \"no speech for 15 min\""))
}

@MainActor @Test func speechKeepsRecordingGoing() async throws {
    let clock = Clock()
    let (c, _, _, meT, _, _) = make(clock: clock)
    await c.start(title: "a")
    clock.advance(minutes: 10)
    await meT.emit(Segment(track: .me, start: 600, text: "still here", isFinal: false))
    try await until { c.pending.contains { $0.text == "still here" } || c.lines.contains { $0.text == "still here" } }
    clock.advance(minutes: 10)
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

/// Waits, up to 2 s, for the controller to have seen something.
@MainActor private func until(_ done: () -> Bool) async throws {
    for _ in 0..<200 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
    #expect(done())
}
