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

// MARK: - Rewriting after the final pass

private func writtenFile(status: MeetingInfo.Status = .processing) throws -> URL {
    var i = info()
    i.status = status
    let u = tmpDir().appendingPathComponent("m.md")
    let w = try MarkdownWriter(url: u, info: i)
    try w.finish(info: i, lines: [TranscriptLine(start: 1, speaker: "Others", text: "live text")])
    return u
}

@Test func statusReadsProcessing() throws {
    #expect(MeetingFile.status(of: try writtenFile()) == .processing)
    #expect(MeetingFile.status(of: try writtenFile(status: .final)) == .final)
    #expect(MeetingFile.status(of: tmpDir().appendingPathComponent("none.md")) == nil)
}

@Test func rewriteReplacesFieldsAndBody() throws {
    let u = try writtenFile()
    try MeetingFile.rewrite(url: u, lines: [
        TranscriptLine(start: 5, speaker: "Speaker 2", text: "later"),
        TranscriptLine(start: 2, speaker: "Speaker 1", text: "earlier"),
    ], set: ["status": "final", "speakers": MeetingFile.yamlList(["Speaker 1", "Speaker 2"])])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("status: final\n"))
    #expect(text.contains("speakers: [\"Speaker 1\", \"Speaker 2\"]\n"))
    #expect(!text.contains("live text"))
    #expect(text.hasSuffix("---\n\n[00:00:02] Speaker 1: earlier\n\n[00:00:05] Speaker 2: later\n"))
    #expect(text.contains("title: \"Weekly sync\"\n"))
}

@Test func rewriteAddsMissingField() throws {
    let u = try writtenFile()
    try MeetingFile.rewrite(url: u, lines: nil, set: ["final_pass_error": MeetingFile.yamlString("boom")])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("final_pass_error: \"boom\"\n---\n"))
}

@Test func rewriteKeepsBodyWhenLinesNil() throws {
    let u = try writtenFile()
    try MeetingFile.rewrite(url: u, lines: nil, set: ["status": "final"])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("[00:00:01] Others: live text"))
    #expect(MeetingFile.status(of: u) == .final)
}

@Test func rewriteOfDeletedFileThrowsAndCreatesNothing() throws {
    let u = try writtenFile()
    try FileManager.default.removeItem(at: u)
    #expect(throws: (any Error).self) { try MeetingFile.rewrite(url: u, lines: [], set: ["status": "final"]) }
    #expect(!FileManager.default.fileExists(atPath: u.path))
}

@Test func emptyFrontMatterDoesNotCrash() throws {
    let u = tmpDir().appendingPathComponent("notes.md")
    try "---\n---\nsome notes\n".write(to: u, atomically: true, encoding: .utf8)
    #expect(MeetingFile.status(of: u) == nil)
}

private func finalFile(_ body: String, speakers: [String]) throws -> URL {
    let u = tmpDir().appendingPathComponent("2026-12-19-1334-sync.md")
    try ("---\ntitle: \"Sync\"\nspeakers: \(MeetingFile.yamlList(speakers))\nstatus: final\n---\n" + body)
        .write(to: u, atomically: true, encoding: .utf8)
    return u
}

@Test func renameChangesOnlySpeakerField() throws {
    let u = try finalFile("""

        [00:00:01] Aaron: Speaker 1: are you there?

        [00:00:03] Speaker 1: Yes, Speaker 2 too.

        [00:00:05] Speaker 2: Hi.

        """, speakers: ["Aaron", "Speaker 1", "Speaker 2"])
    try MeetingFile.renameSpeakers(url: u, ["Speaker 1": "Anna"])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("[00:00:01] Aaron: Speaker 1: are you there?\n"))
    #expect(text.contains("[00:00:03] Anna: Yes, Speaker 2 too.\n"))
    #expect(text.contains("[00:00:05] Speaker 2: Hi.\n"))
    #expect(text.contains("speakers: [\"Aaron\", \"Anna\", \"Speaker 2\"]\n"))
    #expect(text.contains("title: \"Sync\"\n"))
}

@Test func renameMergesIntoExistingName() throws {
    let u = try finalFile("\n[00:00:03] Speaker 1: One.\n\n[00:00:05] Speaker 2: Two.\n",
                          speakers: ["Speaker 1", "Speaker 2"])
    try MeetingFile.renameSpeakers(url: u, ["Speaker 1": "Anna", "Speaker 2": "Anna"])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("[00:00:03] Anna: One.\n\n[00:00:05] Anna: Two.\n"))
    #expect(text.contains("speakers: [\"Anna\"]\n"))
}

@Test func renameSwapsNames() throws {
    let u = try finalFile("\n[00:00:03] Anna: One.\n\n[00:00:05] Bo: Two.\n", speakers: ["Anna", "Bo"])
    try MeetingFile.renameSpeakers(url: u, ["Anna": "Bo", "Bo": "Anna"])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("[00:00:03] Bo: One.\n\n[00:00:05] Anna: Two.\n"))
    #expect(text.contains("speakers: [\"Bo\", \"Anna\"]\n"))
}

@Test func renameKeepsHandEditedText() throws {
    let u = try finalFile("\n## Notes\n\nAsk Speaker 1 about the budget.\n\n[00:01:00] Speaker 1: Sure.\n",
                          speakers: ["Speaker 1"])
    try MeetingFile.renameSpeakers(url: u, ["Speaker 1": "Anna"])
    let text = try String(contentsOf: u, encoding: .utf8)
    #expect(text.contains("\n## Notes\n\nAsk Speaker 1 about the budget.\n\n[00:01:00] Anna: Sure.\n"))
}

@Test func linesParsesBody() throws {
    let u = try finalFile("\n## Notes\n\n[00:00:03] Speaker 1: One: two.\n\n[01:02:03] Aaron: Hi\n", speakers: [])
    #expect(MeetingFile.lines(of: u) == [
        TranscriptLine(start: 3, speaker: "Speaker 1", text: "One: two."),
        TranscriptLine(start: 3723, speaker: "Aaron", text: "Hi"),
    ])
}

@Test func meetingStartIsReadFromTheFrontMatter() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("start-\(UUID().uuidString).md")
    try "---\ntitle: \"Meeting\"\nstart: 2026-12-21T09:00:54Z\nstatus: final\n---\n\n".write(to: url, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(MeetingFile.start(of: url) == ISO8601DateFormatter().date(from: "2026-12-21T09:00:54Z"))
}
