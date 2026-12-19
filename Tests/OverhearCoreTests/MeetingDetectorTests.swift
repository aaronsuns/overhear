import Testing
@testable import OverhearCore

/// Feeds one observation a second from `from` to `to` (inclusive) and collects events.
private func run(_ d: inout MeetingDetector, _ from: Int, _ to: Int, input: Bool, output: Bool)
    -> [(Int, MeetingDetector.Event)] {
    (from...to).compactMap { t in d.observe(input: input, output: output, at: Double(t)).map { (t, $0) } }
}

@Test func inputForThreeSecondsStarts() {
    var d = MeetingDetector()
    let e = run(&d, 0, 3, input: true, output: true)
    #expect(e.map(\.0) == [3] && e.map(\.1) == [.started])
    #expect(d.inMeeting)
}

@Test func outputAloneNeverStarts() {
    var d = MeetingDetector()
    #expect(run(&d, 0, 120, input: false, output: true).isEmpty)
    #expect(!d.inMeeting)
}

@Test func briefInputBlipDoesNotStart() {
    var d = MeetingDetector()
    #expect(run(&d, 0, 1, input: true, output: false).isEmpty)
    #expect(run(&d, 2, 2, input: false, output: false).isEmpty)
    #expect(run(&d, 3, 4, input: true, output: false).isEmpty)
}

@Test func muteKeepsMeetingWhileOutputRuns() {
    var d = MeetingDetector()
    _ = run(&d, 0, 3, input: true, output: true)
    #expect(run(&d, 4, 304, input: false, output: true).isEmpty)
    #expect(d.inMeeting)
}

@Test func endsTwentySecondsAfterBothStop() {
    var d = MeetingDetector()
    _ = run(&d, 0, 9, input: true, output: true)
    #expect(run(&d, 10, 29, input: false, output: false).isEmpty)
    #expect(run(&d, 30, 30, input: false, output: false).map(\.1) == [.ended])
    #expect(!d.inMeeting)
}

@Test func shortGapDoesNotEnd() {
    var d = MeetingDetector()
    _ = run(&d, 0, 9, input: true, output: true)
    #expect(run(&d, 10, 24, input: false, output: false).isEmpty)
    #expect(run(&d, 25, 60, input: true, output: true).isEmpty)
    #expect(d.inMeeting)
}

@Test func startsAgainAfterEnd() {
    var d = MeetingDetector()
    _ = run(&d, 0, 9, input: true, output: true)
    _ = run(&d, 10, 30, input: false, output: false)
    #expect(run(&d, 31, 34, input: true, output: true).map(\.1) == [.started])
}
