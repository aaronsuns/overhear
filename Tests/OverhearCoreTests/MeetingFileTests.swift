import Foundation
import Testing
@testable import OverhearCore

private func tmpDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-mf-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func info(_ title: String = "Weekly sync") -> MeetingInfo {
    // 2026-12-18 09:05:00 UTC
    MeetingInfo(title: title, start: Date(timeIntervalSince1970: 1_797_584_700), end: nil, app: "Microsoft Teams",
                languages: [], attendees: [], speakers: ["Me", "Others"], model: "parakeet-tdt-0.6b-v3",
                version: "0.1.0", status: .live)
}

@Test func slugKeepsSwedishLetters() { #expect(MeetingFile.slug("Möte om åtgärder") == "mote-om-atgarder") }
@Test func slugStripsPathCharacters() { #expect(MeetingFile.slug("../a/b: c 🚀") == "a-b-c") }
@Test func emptySlugFallsBack() { #expect(MeetingFile.slug("🚀") == "meeting") }
@Test func slugMaxLength() { #expect(MeetingFile.slug(String(repeating: "abc ", count: 40)).count <= 60) }

@Test func fileName() {
    let u = MeetingFile.url(in: tmpDir(), info: info(), calendar: utc)
    #expect(u.lastPathComponent == "2026-12-18-0905-weekly-sync.md")
}

@Test func sameMinuteGetsSuffix() throws {
    let dir = tmpDir()
    try "x".write(to: dir.appendingPathComponent("2026-12-18-0905-weekly-sync.md"), atomically: true, encoding: .utf8)
    #expect(MeetingFile.url(in: dir, info: info(), calendar: utc).lastPathComponent == "2026-12-18-0905-weekly-sync-2.md")
}

@Test func createsMissingFolder() throws {
    let u = tmpDir().appendingPathComponent("a/b/c/m.md")
    _ = try MarkdownWriter(url: u, info: info())
    #expect(FileManager.default.fileExists(atPath: u.path))
}

@Test func throwsOnUnwritableFolder() throws {
    let dir = tmpDir()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
    #expect(throws: (any Error).self) { _ = try MarkdownWriter(url: dir.appendingPathComponent("m.md"), info: info()) }
}

@Test func frontMatterAndLines() throws {
    let u = tmpDir().appendingPathComponent("m.md")
    let w = try MarkdownWriter(url: u, info: info())
    try w.append([TranscriptLine(start: 2, speaker: "Me", text: "first"),
                  TranscriptLine(start: 4, speaker: "Others", text: "second")])
    var done = info(); done.status = .final; done.end = done.start.addingTimeInterval(60)
    try w.finish(info: done)
    let s = try String(contentsOf: u, encoding: .utf8)
    #expect(s.hasPrefix("---\n"))
    #expect(s.contains("status: final\n"))
    #expect(s.contains("title: \"Weekly sync\"\n"))
    #expect(s.contains("\n[00:00:02] Me: first\n"))
    #expect(s.contains("\n[00:00:04] Others: second\n"))
}

@Test func appendIsDurable() throws {
    let u = tmpDir().appendingPathComponent("m.md")
    let w = try MarkdownWriter(url: u, info: info())
    try w.append([TranscriptLine(start: 2, speaker: "Me", text: "kept")])
    #expect(try String(contentsOf: u, encoding: .utf8).contains("[00:00:02] Me: kept"))
    #expect(try String(contentsOf: u, encoding: .utf8).contains("status: live"))
}

@Test func finishRewritesFrontMatterOnly() throws {
    let u = tmpDir().appendingPathComponent("m.md")
    let w = try MarkdownWriter(url: u, info: info())
    try w.append([TranscriptLine(start: 2, speaker: "Me", text: "a")])
    var done = info(); done.status = .final; done.end = done.start.addingTimeInterval(60)
    try w.finish(info: done)
    let s = try String(contentsOf: u, encoding: .utf8)
    #expect(s.components(separatedBy: "[00:00:02] Me: a").count == 2)
    #expect(s.contains("end: 2026-12-18T09:06:00Z"))
    #expect(!s.contains("status: live"))
}

@Test func titleWithQuotesIsEscaped() throws {
    let u = tmpDir().appendingPathComponent("m.md")
    _ = try MarkdownWriter(url: u, info: info(#"Say "hi": now"#))
    #expect(try String(contentsOf: u, encoding: .utf8).contains(#"title: "Say \"hi\": now""#))
}

@Test func linesAreSeparatedByBlankLines() throws {
    // Markdown joins lines without a blank line between them into one paragraph.
    let u = tmpDir().appendingPathComponent("blank.md")
    let w = try MarkdownWriter(url: u, info: info())
    try w.append([TranscriptLine(start: 2, speaker: "Me", text: "first")])
    try w.append([TranscriptLine(start: 4, speaker: "Others", text: "second")])
    #expect(try String(contentsOf: u, encoding: .utf8).contains("[00:00:02] Me: first\n\n[00:00:04] Others: second\n"))
    var done = info(); done.status = .final
    try w.finish(info: done, lines: [TranscriptLine(start: 4, speaker: "Others", text: "second"),
                                     TranscriptLine(start: 2, speaker: "Me", text: "first")])
    let s = try String(contentsOf: u, encoding: .utf8)
    #expect(s.hasSuffix("---\n\n[00:00:02] Me: first\n\n[00:00:04] Others: second\n"))
}
