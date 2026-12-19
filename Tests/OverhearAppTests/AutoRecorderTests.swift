import Foundation
import Testing
@testable import OverhearApp
import OverhearCore

/// What the fake meeting app is doing; tests change it between polls.
final class FakeActivity: @unchecked Sendable {
    var now = MeetingActivity.none
    func inCall() { now = MeetingActivity(input: true, output: true, app: "com.microsoft.teams2") }
    func hungUp() { now = .none }
}

@MainActor
private func makeAuto(autoRecord: Bool = true, me: FakeSourceBox? = nil)
    -> (AutoRecorder, MeetingController, FakeActivity, Clock, URL) {
    let clock = Clock()
    let (c, meSrc, _, _, _, dir) = make(clock: clock)
    me?.source = meSrc
    var s = c.settings
    s.autoRecord = autoRecord
    c.settings = s
    let activity = FakeActivity()
    let a = AutoRecorder(controller: c, settings: { s }, activity: { activity.now },
                         title: { "Weekly sync" }, now: { clock.now })
    return (a, c, activity, clock, dir)
}

final class FakeSourceBox { var source: FakeSource? }

/// Polls once a second of fake time, `seconds` times.
@MainActor private func run(_ a: AutoRecorder, _ clock: Clock, seconds: Int) async {
    for _ in 0..<seconds {
        clock.advance(minutes: 1.0 / 60)
        await a.poll()
    }
}

@MainActor @Test func meetingStartsAndStopsRecording() async throws {
    let (a, c, act, clock, dir) = makeAuto()
    act.inCall()
    await run(a, clock, seconds: 5)
    #expect(c.isRecording)
    #expect(c.startedBy == .auto)
    #expect(a.meetingApp == "com.microsoft.teams2")
    act.hungUp()
    await run(a, clock, seconds: 25)
    #expect(c.state == .idle)
    #expect(a.meetingApp == nil)
    let s = try String(contentsOf: mdFiles(dir)[0], encoding: .utf8)
    #expect(s.contains("title: \"Weekly sync\"") && s.contains("status: final"))
}

@MainActor @Test func manualStopSkipsRestOfMeeting() async throws {
    let (a, c, act, clock, dir) = makeAuto()
    act.inCall()
    await run(a, clock, seconds: 5)
    await c.stop()
    await run(a, clock, seconds: 60)
    #expect(c.state == .idle)
    #expect(mdFiles(dir).count == 1)
    // The next meeting is recorded again.
    act.hungUp()
    await run(a, clock, seconds: 25)
    act.inCall()
    await run(a, clock, seconds: 5)
    #expect(c.isRecording)
    await c.stop()
}

@MainActor @Test func manualRecordingIsLeftAlone() async throws {
    let (a, c, act, clock, _) = makeAuto()
    await c.start(title: "by hand")
    act.inCall()
    await run(a, clock, seconds: 5)
    act.hungUp()
    await run(a, clock, seconds: 25)
    #expect(c.isRecording)
    #expect(c.startedBy == .manual)
    await c.stop()
}

@MainActor @Test func autoRecordOffDoesNothing() async throws {
    let (a, c, act, clock, dir) = makeAuto(autoRecord: false)
    act.inCall()
    await run(a, clock, seconds: 10)
    #expect(c.state == .idle)
    #expect(mdFiles(dir).isEmpty)
}

@MainActor @Test func skipDiscardsFiles() async throws {
    let (a, c, act, clock, dir) = makeAuto()
    act.inCall()
    await run(a, clock, seconds: 5)
    #expect(c.isRecording)
    await a.skipCurrentMeeting()
    #expect(c.state == .idle)
    await run(a, clock, seconds: 60)
    #expect(c.state == .idle)
    #expect(mdFiles(dir).isEmpty)
    #expect(audioFiles(dir).isEmpty)
}

@MainActor @Test func discardDeletesTranscriptAndAudio() async throws {
    let (c, me, _, _, _, dir) = make(keepAudioDays: 30)
    await c.start(title: "oops")
    me.sendSecond()
    await c.discard()
    #expect(c.state == .idle)
    #expect(mdFiles(dir).isEmpty)
    #expect(audioFiles(dir).isEmpty)
}

@MainActor @Test func discardKeepsOtherMeetingsAudio() async throws {
    let (c, _, _, _, _, dir) = make(keepAudioDays: 30)
    let rec = c.settings.audioFolder
    try FileManager.default.createDirectory(at: rec, withIntermediateDirectories: true)
    let older = rec.appendingPathComponent("2026-12-10-0900-standup-me.m4a")
    try Data([1]).write(to: older)
    try FileManager.default.setAttributes([.modificationDate: Date() - 5 * 86_400], ofItemAtPath: older.path)
    await c.start(title: "oops")
    await c.discard()
    #expect(FileManager.default.fileExists(atPath: older.path))
    #expect(mdFiles(dir).isEmpty)
}

@MainActor @Test func failedStartIsRetried() async throws {
    let box = FakeSourceBox()
    let (a, c, act, clock, _) = makeAuto(me: box)
    box.source?.failStarts = 1
    act.inCall()
    await run(a, clock, seconds: 5)
    #expect(c.state == .idle)
    await run(a, clock, seconds: 40)
    #expect(c.isRecording)
    await c.stop()
}

@MainActor @Test func manualRecordingStoppedMidMeetingHandsOver() async throws {
    let (a, c, act, clock, _) = makeAuto()
    await c.start(title: "in person")
    act.inCall()
    await run(a, clock, seconds: 5)
    await c.stop()   // the user stops the in-person recording; the call is still on
    await run(a, clock, seconds: 3)
    #expect(c.isRecording)
    #expect(c.startedBy == .auto)
    await c.stop()
}

@MainActor @Test func quietSpellDoesNotEndDetectedMeeting() async throws {
    let (a, c, act, clock, _) = makeAuto()
    act.inCall()
    await run(a, clock, seconds: 5)
    clock.advance(minutes: 30)   // a long break with nobody speaking, call still open
    await c.checkAutoStop()
    await run(a, clock, seconds: 2)
    #expect(c.isRecording)
    await c.stop()
}

@MainActor @Test func skipAfterMeetingEndedDeletesItsFiles() async throws {
    let (a, c, act, clock, dir) = makeAuto()
    act.inCall()
    await run(a, clock, seconds: 5)
    guard case let .recording(_, url) = c.state else { Issue.record("not recording"); return }
    act.hungUp()
    await run(a, clock, seconds: 25)
    #expect(c.state == .idle && mdFiles(dir).count == 1)
    await a.skip(recording: url)
    #expect(mdFiles(dir).isEmpty)
    #expect(audioFiles(dir).isEmpty)
}

@MainActor @Test func staleSkipLeavesNewerMeetingAlone() async throws {
    let (a, c, act, clock, dir) = makeAuto()
    act.inCall()
    await run(a, clock, seconds: 5)
    guard case let .recording(_, first) = c.state else { Issue.record("not recording"); return }
    act.hungUp()
    await run(a, clock, seconds: 25)
    try FileManager.default.removeItem(at: first)   // the user already deleted it
    clock.advance(minutes: 1)
    act.inCall()
    await run(a, clock, seconds: 5)
    #expect(c.isRecording)
    await a.skip(recording: first)   // a click on the old notification
    #expect(c.isRecording)
    await c.stop()
    #expect(mdFiles(dir).count == 1)
}
