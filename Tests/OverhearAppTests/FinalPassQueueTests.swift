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
private func meeting(in dir: URL, audio: Bool = true, title: String = "Sync") throws -> URL {
    let info = MeetingInfo(title: title, start: Date(), end: Date(), app: "Teams", languages: [], attendees: [],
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
                   voices: [String: [Float]] = [:],
                   event: MeetingEvent? = nil, renamed: Renames = Renames(), known: [String] = [],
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
        process: { me, others, _ in
            calls.add(me, others)
            let r = try result()
            return FinalResult(lines: r.0, speakers: r.1, voices: voices)
        },
        voicesFolder: dir.appendingPathComponent("voices"),
        pollSeconds: 0.05,
        event: { date in renamed.asked = date; return event },
        libraryNames: { known })
}

@MainActor private final class Renames {
    var asked: Date?
}

private func text(_ u: URL) throws -> String { try String(contentsOf: u, encoding: .utf8) }

/// Waits until `condition` holds (fails the test after 5 s), instead of guessing a delay.
@MainActor
private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 {
        if condition() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    Issue.record("condition not met within 5 s", sourceLocation: sourceLocation)
}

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

// MARK: - Crashes and meetings that start during the pass

@MainActor @Test func passThatCrashedIsNotRetried() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    // A previous launch started the pass and never finished it.
    try MeetingFile.rewrite(url: md, lines: nil, set: ["final_pass_attempts": "1"])
    let calls = Calls()
    let q = queue(dir, calls: calls)
    q.resumeUnfinished(in: dir)
    await q.idle()
    #expect(calls.count == 0)
    let t = try text(md)
    #expect(t.contains("status: final\n"))
    #expect(t.contains("final_pass_error: "))
    #expect(t.contains("Others: live"))
}

@MainActor @Test func finishedPassLeavesNoAttemptMark() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir)
    q.enqueue(md)
    await q.idle()
    #expect(!(try text(md)).contains("final_pass_attempts"))
}

/// A process that runs until cancelled, the first `slowRuns` times.
private final class Slow: @unchecked Sendable {
    private let lock = NSLock()
    private var runs = 0
    let slowRuns: Int
    init(slowRuns: Int) { self.slowRuns = slowRuns }
    func next() -> Int { lock.lock(); defer { lock.unlock() }; runs += 1; return runs }
    var count: Int { lock.lock(); defer { lock.unlock() }; return runs }
}

@MainActor
private func slowQueue(_ dir: URL, slow: Slow, recording: @escaping @MainActor () -> Bool) -> FinalPassQueue {
    var s = Settings.default
    s.outputFolder = dir
    s.audioFolder = dir.appendingPathComponent("recordings")
    return FinalPassQueue(settings: { s }, isRecording: recording, process: { _, _, _ in
        if slow.next() <= slow.slowRuns {
            while true { try await Task.sleep(nanoseconds: 10_000_000) }   // throws when cancelled
        }
        return FinalResult(lines: [TranscriptLine(start: 2, speaker: "Speaker 1", text: "final")], speakers: ["Speaker 1"])
    }, voicesFolder: dir.appendingPathComponent("voices"), pollSeconds: 0.05)
}

@MainActor @Test func meetingStartingStopsThePassAndItRunsAgainAfter() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    var recording = false
    let slow = Slow(slowRuns: 1)
    let q = slowQueue(dir, slow: slow, recording: { recording })
    q.enqueue(md)
    try await waitFor { slow.count == 1 }
    recording = true
    // Stopped: the attempt mark comes off and the file waits, still processing.
    try await waitFor { !((try? text(md)) ?? "").contains("final_pass_attempts") }
    #expect(slow.count == 1)
    #expect(MeetingFile.status(of: md) == .processing)
    #expect(!(try text(md)).contains("final_pass_error"))
    recording = false
    await q.idle()
    #expect(slow.count == 2)
    #expect(try text(md).contains("Speaker 1: final"))
}

@MainActor @Test func discardDuringPassStopsIt() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let slow = Slow(slowRuns: 1)
    let q = slowQueue(dir, slow: slow, recording: { false })
    q.enqueue(md)
    try await waitFor { slow.count == 1 }
    try FileManager.default.removeItem(at: md)
    await q.idle()
    #expect(q.current == nil)
    #expect(!FileManager.default.fileExists(atPath: md.path))
}

@MainActor @Test func quitDuringPassResumesNextLaunch() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let slow = Slow(slowRuns: 1)
    let q = slowQueue(dir, slow: slow, recording: { false })
    q.enqueue(md)
    try await waitFor { slow.count == 1 }
    q.prepareForQuit()
    // Next launch: a fresh queue runs it again rather than giving up.
    let calls = Calls()
    let next = queue(dir, calls: calls)
    next.resumeUnfinished(in: dir)
    await next.idle()
    #expect(calls.count == 1)
    #expect(try text(md).contains("Speaker 1: final"))
}

@MainActor @Test func writesMeetingVoices() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, voices: ["Speaker 1": [1, 0], "Anna": [0, 1]])
    q.enqueue(md)
    await q.idle()
    let saved = MeetingVoices.load(dir.appendingPathComponent("voices/2026-12-19-1000-sync.json"))
    #expect(saved == [MeetingVoice(id: "Anna", label: "Anna", embedding: [0, 1]),
                      MeetingVoice(id: "Speaker 1", label: "Speaker 1", embedding: [1, 0])])
}

@MainActor @Test func noVoicesNoMeetingVoicesFile() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir)
    q.enqueue(md)
    await q.idle()
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("voices/2026-12-19-1000-sync.json").path))
}

@MainActor @Test func passWithoutVoicesRemovesStaleVoices() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let stale = dir.appendingPathComponent("voices/2026-12-19-1000-sync.json")
    try MeetingVoices.save([MeetingVoice(id: "Speaker 1", label: "Speaker 1", embedding: [1])], to: stale)
    let q = queue(dir)
    q.enqueue(md)
    await q.idle()
    #expect(!FileManager.default.fileExists(atPath: stale.path))
}


@MainActor @Test func placeholderTitleAndEmptyAttendeesComeFromTheCalendar() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir, title: "Meeting")
    let r = Renames()
    let q = queue(dir, event: MeetingEvent(title: "Weekly sync", attendees: ["Anna Berg", "Bo Ek"]), renamed: r)
    q.enqueue(md)
    await q.idle()
    #expect(MeetingFile.field("title", of: md) == "\"Weekly sync\"")
    #expect(MeetingFile.field("attendees", of: md) == "[\"Anna Berg\", \"Bo Ek\"]")
    #expect(r.asked != nil && abs(r.asked!.timeIntervalSince(MeetingFile.start(of: md)!)) < 1)
}

@MainActor @Test func aTitleAlreadyGivenIsKept() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, event: MeetingEvent(title: "Weekly sync", attendees: ["Anna Berg"]))
    q.enqueue(md)
    await q.idle()
    #expect(MeetingFile.field("title", of: md) == "\"Sync\"")
    #expect(MeetingFile.field("attendees", of: md) == "[\"Anna Berg\"]")
}

@MainActor @Test func aFirstNameVoiceGetsTheAttendeesFullName() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let r = Renames()
    let q = queue(dir, voices: ["Anna": [0, 1]], event: MeetingEvent(title: "Sync", attendees: ["Anna Berg"]), renamed: r,
                  result: { ([TranscriptLine(start: 2, speaker: "Anna", text: "final")], ["Me", "Anna"]) })
    q.enqueue(md)
    await q.idle()
    #expect(try text(md).contains("Anna Berg: final"))
    #expect(MeetingFile.field("speakers", of: md) == "[\"Me\", \"Anna Berg\"]")
    #expect(MeetingVoices.load(dir.appendingPathComponent("voices/2026-12-19-1000-sync.json")).map(\.label) == ["Anna Berg"])
}

@MainActor @Test func withoutAnEventNothingIsAdded() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir, title: "Meeting")
    let r = Renames()
    let q = queue(dir, voices: ["Anna": [0, 1]], renamed: r,
                  result: { ([TranscriptLine(start: 2, speaker: "Anna", text: "final")], ["Me", "Anna"]) })
    q.enqueue(md)
    await q.idle()
    #expect(MeetingFile.field("title", of: md) == "\"Meeting\"")
    #expect(MeetingFile.field("attendees", of: md) == "[]")
    #expect(try text(md).contains("Anna: final"))
}


@MainActor @Test func aFullNameOfAnotherKnownVoiceIsNotGiven() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir)
    let q = queue(dir, voices: ["Anna": [0, 1]], event: MeetingEvent(title: "Sync", attendees: ["Anna Berg"]),
                  known: ["Anna", "Anna Berg"],
                  result: { ([TranscriptLine(start: 2, speaker: "Anna", text: "final")], ["Me", "Anna"]) })
    q.enqueue(md)
    await q.idle()
    #expect(try text(md).contains("Anna: final"))
}

@MainActor @Test func aPassWithNoLinesStillGetsTheCalendarFields() async throws {
    let dir = tmpDir()
    let md = try meeting(in: dir, title: "Meeting")
    let q = queue(dir, event: MeetingEvent(title: "Weekly sync", attendees: ["Anna Berg"]), result: { ([], []) })
    q.enqueue(md)
    await q.idle()
    #expect(MeetingFile.field("title", of: md) == "\"Weekly sync\"")
    #expect(MeetingFile.field("attendees", of: md) == "[\"Anna Berg\"]")
}
