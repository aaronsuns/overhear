import Foundation
import Testing
@testable import OverhearCore

private func file(_ dir: URL, _ name: String, daysOld: Double, now: Date) throws -> URL {
    let u = dir.appendingPathComponent(name)
    try Data([1]).write(to: u)
    try FileManager.default.setAttributes([.modificationDate: now - daysOld * 86_400], ofItemAtPath: u.path)
    return u
}

@Test func sweepDeletesOnlyOldRecordings() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ret-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = Date()
    let old = try file(dir, "2026-11-01-0900-a-me.m4a", daysOld: 31, now: now)
    let oldCaf = try file(dir, "2026-11-01-0900-b-others.caf", daysOld: 40, now: now)
    let fresh = try file(dir, "2026-12-01-0900-c-me.m4a", daysOld: 29, now: now)
    let other = try file(dir, "notes.txt", daysOld: 99, now: now)
    let removed = AudioRetention.sweep(folder: dir, keepDays: 30, now: now)
    #expect(Set(removed.map(\.lastPathComponent)) == ["2026-11-01-0900-a-me.m4a", "2026-11-01-0900-b-others.caf"])
    let fm = FileManager.default
    #expect(!fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: oldCaf.path))
    #expect(fm.fileExists(atPath: fresh.path) && fm.fileExists(atPath: other.path))
}

@Test func sweepWithKeepNoneStillSparesTodaysFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ret-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = Date()
    _ = try file(dir, "2026-12-19-1200-live-me.caf", daysOld: 0.01, now: now)
    _ = try file(dir, "2026-12-17-1200-crash-me.caf", daysOld: 2, now: now)
    #expect(AudioRetention.sweep(folder: dir, keepDays: 0, now: now).map(\.lastPathComponent) == ["2026-12-17-1200-crash-me.caf"])
}

@Test func sweepOfMissingFolderIsQuiet() {
    #expect(AudioRetention.sweep(folder: URL(fileURLWithPath: "/nonexistent-\(UUID())"), keepDays: 30).isEmpty)
}

@Test func sweepLeavesOtherPeoplesAudioAlone() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ret-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = Date()
    _ = try file(dir, "Voice memo.m4a", daysOld: 90, now: now)
    _ = try file(dir, "song.caf", daysOld: 90, now: now)
    _ = try file(dir, "2026-01-01-0900-x-them.m4a", daysOld: 90, now: now)
    _ = try file(dir, "2026-01-01-0900-standup-others.m4a", daysOld: 90, now: now)
    #expect(AudioRetention.sweep(folder: dir, keepDays: 30, now: now).map(\.lastPathComponent)
            == ["2026-01-01-0900-standup-others.m4a"])
}
