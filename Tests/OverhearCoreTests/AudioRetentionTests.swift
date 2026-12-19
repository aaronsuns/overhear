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
    let old = try file(dir, "a-me.m4a", daysOld: 31, now: now)
    let oldCaf = try file(dir, "b-others.caf", daysOld: 40, now: now)
    let fresh = try file(dir, "c-me.m4a", daysOld: 29, now: now)
    let other = try file(dir, "notes.txt", daysOld: 99, now: now)
    let removed = AudioRetention.sweep(folder: dir, keepDays: 30, now: now)
    #expect(Set(removed.map(\.lastPathComponent)) == ["a-me.m4a", "b-others.caf"])
    let fm = FileManager.default
    #expect(!fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: oldCaf.path))
    #expect(fm.fileExists(atPath: fresh.path) && fm.fileExists(atPath: other.path))
}

@Test func sweepWithKeepNoneStillSparesTodaysFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ret-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = Date()
    _ = try file(dir, "live-me.caf", daysOld: 0.01, now: now)
    _ = try file(dir, "crash-me.caf", daysOld: 2, now: now)
    #expect(AudioRetention.sweep(folder: dir, keepDays: 0, now: now).map(\.lastPathComponent) == ["crash-me.caf"])
}

@Test func sweepOfMissingFolderIsQuiet() {
    #expect(AudioRetention.sweep(folder: URL(fileURLWithPath: "/nonexistent-\(UUID())"), keepDays: 30).isEmpty)
}
