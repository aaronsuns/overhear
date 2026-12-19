import Foundation
import Testing
@testable import OverhearApp
import OverhearCore

private func tmpDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-fq-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u.appendingPathComponent("recordings"), withIntermediateDirectories: true)
    return u
}

/// A transcript with `status: processing` and one live line, plus its two audio files.
private func meeting(in dir: URL, audio: Bool = true) throws -> URL {
    let info = MeetingInfo(title: "Sync", start: Date(), end: Date(), app: "Teams", languages: [], attendees: [],
                           speakers: ["Me", "Others"], model: "live", version: "t", status: .processing)
    let url = dir.appendingPathComponent("2026-12-19-1000-sync.md")
    try MarkdownWriter(url: url, info: info).finish(info: info, lines: [TranscriptLine(start: 1, speaker: "Others", text: "live")])
    if audio {
        for t in ["me", "others"] {
            try Data("x".utf8).write(to: dir.appendingPathComponent("recordings/2026-12-19-1000-sync-\(t).m4a"))
        }
    }
    return url
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(URL?, URL?)] = []
    func add(_ me: URL?, _ others: URL?) { lock.lock(); items.append((me, others)); lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return items.count }
    var last: (URL?, URL?)? { lock.lock(); defer { lock.unlock() }; return items.last }
}

@MainActor
private func queue(_ dir: URL, keepDays: Int = 30, recording: @escaping @MainActor () -> Bool = { false },
                   calls: Calls = Calls(),
                   result: @escaping @Sendable () throws -> ([TranscriptLine], [String]) = {
                       ([TranscriptLine(start: 2, speaker: "Speaker 1", text: "final")], ["Me", "Speaker 1"])
                   }) -> FinalPassQueue {
    var s = Settings.default
    s.outputFolder = dir
    s.audioFolder = dir.appendingPathComponent("recordings")
    s.keepAudioDays = keepDays
    s.myName = "Aaron"
    return FinalPassQueue(
        settings: { s }, isRecording: recording,
        process: { me, others, _ in calls.add(me, others); let r = try result(); return (r.0, r.1) },
        pollSeconds: 0.05)
}

private func text(_ u: URL) throws -> String { try String(contentsOf: u, encoding: .utf8) }

@MainActor @Test func rewritesWithSpeakersAndFinal() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let calls = Calls()
    let q = queue(dir, calls: calls)
    q.enqueue(md)
    await q.idle()
    let t = try text(md)
    #expect(t.contains("status: final\n"))
    #expect(t.contains("speakers: [\"Me\", \"Speaker 1\"]\n"))
    #expect(t.contains("[00:00:02] Speaker 1: final"))
    #expect(!t.contains("live\n"))
    #expect(calls.last?.0?.lastPathComponent == "2026-12-19-1000-sync-me.m4a")
    #expect(calls.last?.1?.lastPathComponent == "2026-12-19-1000-sync-others.m4a")
}

@MainActor @Test func processesAfterRecordingEnds() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    var recording = true
    let calls = Calls()
    let q = queue(dir, recording: { recording }, calls: calls)
    q.enqueue(md)
    try await Task.sleep(nanoseconds: 300_000_000)
    #expect(calls.count == 0)
    recording = false
    await q.idle()
    #expect(calls.count == 1)
}

@MainActor @Test func failureKeepsLiveLinesAndMarksError() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, result: { throw CocoaError(.featureUnsupported) })
    q.enqueue(md)
    await q.idle()
    let t = try text(md)
    #expect(t.contains("status: final\n"))
    #expect(t.contains("final_pass_error: "))
    #expect(t.contains("Others: live"))
}

@MainActor @Test func emptyResultKeepsLiveLines() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, result: { ([], []) })
    q.enqueue(md)
    await q.idle()
    let t = try text(md)
    #expect(t.contains("status: final\n"))
    #expect(t.contains("Others: live"))
}

@MainActor @Test func deletedTranscriptIsSkipped() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    try FileManager.default.removeItem(at: md)
    let calls = Calls()
    let q = queue(dir, calls: calls)
    q.enqueue(md)
    await q.idle()
    #expect(calls.count == 0)
    #expect(!FileManager.default.fileExists(atPath: md.path))
}

@MainActor @Test func transcriptDeletedDuringPassStaysDeleted() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, result: {
        try? FileManager.default.removeItem(at: md)
        return ([TranscriptLine(start: 2, speaker: "Speaker 1", text: "final")], ["Speaker 1"])
    })
    q.enqueue(md)
    await q.idle()
    #expect(!FileManager.default.fileExists(atPath: md.path))
}

@MainActor @Test func resumesProcessingFilesAtLaunch() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let calls = Calls()
    let q = queue(dir, calls: calls)
    q.resumeUnfinished(in: dir)
    await q.idle()
    #expect(calls.count == 1)
    #expect(MeetingFile.status(of: md) == .final)
}

@MainActor @Test func resumeWithoutAudioMarksFinal() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir, audio: false)
    let calls = Calls()
    let q = queue(dir, calls: calls)
    q.resumeUnfinished(in: dir)
    await q.idle()
    #expect(calls.count == 0)
    #expect(MeetingFile.status(of: md) == .final)
    #expect(try text(md).contains("Others: live"))
}

@MainActor @Test func deletesAudioWhenKeepDaysZero() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, keepDays: 0)
    q.enqueue(md)
    await q.idle()
    let left = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("recordings").path)
    #expect(left.isEmpty)
}

@MainActor @Test func keepsAudioWhenKeepDaysSet() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, keepDays: 30)
    q.enqueue(md)
    await q.idle()
    let left = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("recordings").path)
    #expect(left.count == 2)
}
