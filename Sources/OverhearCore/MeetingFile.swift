import Foundation

public struct MeetingInfo: Sendable, Equatable {
    public enum Status: String, Sendable { case live, processing, final }

    public var title: String
    public var start: Date
    public var end: Date?
    public var app: String
    public var languages: [String]
    public var attendees: [String]
    public var speakers: [String]
    public var model: String
    public var version: String
    public var status: Status
    /// Set when the recording stopped by itself, saying why.
    public var stoppedBy: String?

    public init(title: String, start: Date, end: Date?, app: String, languages: [String], attendees: [String],
                speakers: [String], model: String, version: String, status: Status) {
        self.title = title
        self.start = start
        self.end = end
        self.app = app
        self.languages = languages
        self.attendees = attendees
        self.speakers = speakers
        self.model = model
        self.version = version
        self.status = status
    }
}

public enum MeetingFile {
    /// ASCII, lowercase, words joined by "-", at most 60 characters; "meeting" when nothing is left.
    public static func slug(_ title: String) -> String {
        let ascii = title.applyingTransform(StringTransform("Any-Latin; Latin-ASCII; Lower"), reverse: false)
            ?? title.lowercased()
        var out = ""
        var dash = false
        for ch in ascii.unicodeScalars {
            if ("a"..."z").contains(ch) || ("0"..."9").contains(ch) {
                if dash && !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(ch)
                dash = false
            } else {
                dash = true
            }
        }
        if out.count > 60 {
            out = String(out.prefix(60))
            while out.hasSuffix("-") { out.removeLast() }
        }
        return out.isEmpty ? "meeting" : out
    }

    /// `<folder>/YYYY-MM-DD-HHMM-<slug>.md`, with `-2`, `-3`… if that name is taken.
    public static func url(in folder: URL, info: MeetingInfo, calendar: Calendar = .current) -> URL {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: info.start)
        let stem = String(format: "%04d-%02d-%02d-%02d%02d-", c.year!, c.month!, c.day!, c.hour!, c.minute!)
            + slug(info.title)
        var candidate = folder.appendingPathComponent(stem + ".md")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem)-\(n).md")
            n += 1
        }
        return candidate
    }

    /// A string as a quoted YAML value.
    public static func yamlString(_ s: String) -> String {
        let data = try! JSONEncoder().encode(s)
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }

    /// A list of strings as a YAML flow list.
    public static func yamlList(_ a: [String]) -> String { "[" + a.map(yamlString).joined(separator: ", ") + "]" }

    /// The `status:` in a meeting file's front matter; nil if the file is missing or has none.
    public static func status(of url: URL) -> MeetingInfo.Status? {
        field("status", of: url).flatMap(MeetingInfo.Status.init(rawValue:))
    }

    /// A front-matter field's value as written; nil if the file or the field is missing.
    public static func field(_ key: String, of url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8), let (header, _) = split(text) else { return nil }
        for line in header.split(separator: "\n") where line.hasPrefix("\(key): ") {
            return String(line.dropFirst(key.count + 2))
        }
        return nil
    }

    /// Sets front-matter fields (`value` is written as is: use `yamlString`/`yamlList`) and,
    /// when `lines` is given, replaces the body with them in time order. Throws, and writes
    /// nothing, if the file is gone: a transcript deleted meanwhile stays deleted.
    public static func rewrite(url: URL, lines: [TranscriptLine]?, set fields: [String: String],
                               remove: Set<String> = []) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard let (header, oldBody) = split(text) else { throw CocoaError(.fileReadCorruptFile) }
        var fm = header.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { line in !remove.contains { line.hasPrefix("\($0):") } && !line.isEmpty }
        for key in fields.keys.sorted() {
            let line = "\(key): \(fields[key]!)"
            if let i = fm.firstIndex(where: { $0.hasPrefix("\(key): ") || $0 == "\(key):" }) {
                fm[i] = line
            } else {
                fm.append(line)
            }
        }
        let body: String
        if let lines {
            let sorted = lines.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            body = sorted.isEmpty ? "" : "\n" + sorted.map { $0.element.rendered() }.joined(separator: "\n\n") + "\n"
        } else {
            body = oldBody
        }
        let out = "---\n" + fm.joined(separator: "\n") + "\n---\n" + body
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        try Data(out.utf8).write(to: tmp, options: .atomic)
        guard FileManager.default.fileExists(atPath: url.path) else {
            try? FileManager.default.removeItem(at: tmp)
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    }

    /// Front-matter fields (without the "---" lines) and the body after them.
    private static func split(_ text: String) -> (String, String)? {
        guard text.hasPrefix("---\n") else { return nil }
        let afterOpening = text.index(text.startIndex, offsetBy: 4)
        // Empty front matter ("---\n---\n"), as editors leave it when every property is removed.
        if text[afterOpening...].hasPrefix("---\n") {
            return ("", String(text[text.index(afterOpening, offsetBy: 4)...]))
        }
        guard let r = text.range(of: "\n---\n", range: afterOpening..<text.endIndex) else { return nil }
        return (String(text[afterOpening..<r.lowerBound]), String(text[r.upperBound...]))
    }

    static func frontMatter(_ i: MeetingInfo) -> String {
        let iso = ISO8601DateFormatter()
        let q = yamlString, list = yamlList
        return """
        ---
        title: \(q(i.title))
        start: \(iso.string(from: i.start))
        end: \(i.end.map { iso.string(from: $0) } ?? "")
        app: \(q(i.app))
        languages: \(list(i.languages))
        attendees: \(list(i.attendees))
        speakers: \(list(i.speakers))
        model: \(q(i.model))
        overhear_version: \(q(i.version))
        status: \(i.status.rawValue)
        \(i.stoppedBy.map { "stopped: \(q($0))\n" } ?? "")---

        """
    }
}

/// Writes one meeting's Markdown file: front matter, then one line per transcript line.
/// Lines are flushed to disk as they are appended, so a crash keeps everything finalized so far.
public final class MarkdownWriter: @unchecked Sendable {
    public let url: URL
    private var handle: FileHandle?

    public init(url: URL, info: MeetingInfo) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((MeetingFile.frontMatter(info) + "\n").utf8).write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle?.seekToEnd()
    }

    public func append(_ lines: [TranscriptLine]) throws {
        guard !lines.isEmpty, let h = handle else { return }
        // A blank line after each: Markdown joins adjacent lines into one paragraph.
        try h.write(contentsOf: Data(lines.map { $0.rendered() + "\n\n" }.joined().utf8))
        try h.synchronize()
    }

    /// Rewrites the whole file from `lines`, in time order: the live file is appended as lines
    /// arrive, and one that arrived late sits out of place until now. Also recreates the folder
    /// if it was removed during the meeting, so nothing held in memory is lost.
    public func finish(info: MeetingInfo, lines: [TranscriptLine]) throws {
        try? handle?.close()
        handle = nil
        let sorted = lines.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
        let body = sorted.isEmpty ? "" : "\n" + sorted.map { $0.element.rendered() }.joined(separator: "\n\n") + "\n"
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        try Data((MeetingFile.frontMatter(info) + body).utf8).write(to: tmp, options: .atomic)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
    }

    /// Rewrites the front matter (end time, status…) and keeps the lines.
    public func finish(info: MeetingInfo) throws {
        try handle?.close()
        handle = nil
        let text = try String(contentsOf: url, encoding: .utf8)
        // Body = everything after the closing "---" of the front matter.
        let body: Substring
        if let r = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) {
            body = text[r.upperBound...]
        } else {
            body = Substring(text)
        }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        try Data((MeetingFile.frontMatter(info) + body).utf8).write(to: tmp, options: .atomic)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    }
}
