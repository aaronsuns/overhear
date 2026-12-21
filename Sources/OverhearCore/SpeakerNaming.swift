import Foundation

/// Naming the speakers of a finished meeting: the transcript calls them by the new names,
/// and the voices go into the library so later meetings recognise them.
public enum SpeakerNaming {
    public struct InvalidName: Error, Equatable {
        public let name: String
    }

    /// A label the pass made up ("Speaker 3"), not a name.
    public static func isPlaceholder(_ label: String) -> Bool {
        label.range(of: #"^Speaker \d+$"#, options: .regularExpression) != nil
    }

    /// A calendar attendee's name as people say it: "Berg, Anna" becomes "Anna Berg".
    public static func displayName(_ raw: String) -> String {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let name = parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty ? "\(parts[1]) \(parts[0])" : raw
        return name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Names to offer for a voice: the meeting's attendees first, then the library's voices,
    /// without my own name, names already typed for another voice, and names that can't be used.
    public static func suggestions(attendees: [String], library: [String], myName: String, typed: [String]) -> [String] {
        var seen = Set(([myName] + typed).map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        return (attendees.map(displayName) + library).filter {
            VoiceLibrary.isValidName($0) && seen.insert($0.lowercased()).inserted
        }
    }

    /// Transcripts in `outputFolder` that have voices to name, newest first.
    public static func meetings(outputFolder: URL, voicesFolder: URL = VoiceLibrary.meetingsFolder) -> [URL] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: voicesFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .map { outputFolder.appendingPathComponent($0.deletingPathExtension().lastPathComponent + ".md") }
            .filter { fm.fileExists(atPath: $0.path) && !MeetingVoices.load(MeetingVoices.url(for: $0, in: voicesFolder)).isEmpty }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The meeting's voice labels as the transcript has them now, each once.
    public static func labels(transcript: URL, voicesFolder: URL = VoiceLibrary.meetingsFolder) -> [String] {
        var seen = Set<String>()
        return MeetingVoices.load(MeetingVoices.url(for: transcript, in: voicesFolder)).map(\.label)
            .filter { seen.insert($0).inserted }
    }

    /// A couple of things the speaker said, to tell who it was: lines of six words or more
    /// when there are any, else the first lines.
    public static func samples(for label: String, in lines: [TranscriptLine], count: Int = 2) -> [TranscriptLine] {
        let theirs = lines.filter { $0.speaker == label }
        let long = theirs.filter { $0.text.split(separator: " ").count >= 6 }
        return Array((long.isEmpty ? theirs : long).prefix(count))
    }

    /// Applies `names` (current label → typed name). A blank or unchanged name leaves the label
    /// as it is; a name that cannot be a speaker, or is `myName` (your own track), throws before
    /// anything is changed. Only voices renamed in this call change the library: a real name is
    /// learned from this meeting, a "Speaker N" takes back what was learned from it.
    public static func apply(transcript: URL, names: [String: String], myName: String = "",
                             library: inout VoiceLibrary, voicesFolder: URL = VoiceLibrary.meetingsFolder) throws {
        let voicesURL = MeetingVoices.url(for: transcript, in: voicesFolder)
        var voices = MeetingVoices.load(voicesURL)
        let me = myName.trimmingCharacters(in: .whitespaces)
        var renames: [String: String] = [:]
        for (label, typed) in names {
            let name = typed.trimmingCharacters(in: .whitespaces)
            if name.isEmpty || name == label { continue }
            guard VoiceLibrary.isValidName(name), me.isEmpty || name != me else { throw InvalidName(name: name) }
            renames[label] = name
        }
        guard !renames.isEmpty else { return }
        try MeetingFile.renameSpeakers(url: transcript, renames)
        let stem = transcript.deletingPathExtension().lastPathComponent
        for i in voices.indices {
            guard let name = renames[voices[i].label] else { continue }
            voices[i].label = name
            let source = "\(stem)/\(voices[i].id)"
            if isPlaceholder(name) {
                library.unlearn(source: source)
            } else {
                library.learn(name: name, source: source, embedding: voices[i].embedding)
            }
        }
        try MeetingVoices.save(voices, to: voicesURL)
    }

    /// The meeting's date from its file name (`YYYY-MM-DD-HHMM-…`), in local time.
    static func date(ofStem stem: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return f.date(from: String(stem.prefix(15)))
    }

    /// Removes saved meeting voices older than `keepDays`, by the meeting's date. Voices of a
    /// transcript that can't be seen are kept: its folder may just not be mounted yet.
    public static func sweep(outputFolder: URL, voicesFolder: URL = VoiceLibrary.meetingsFolder, keepDays: Int = 30,
                             now: Date = Date()) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: voicesFolder, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? []
        for f in files where f.pathExtension == "json" {
            let date = date(ofStem: f.deletingPathExtension().lastPathComponent)
                ?? (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(date) > Double(keepDays) * 86_400 { try? fm.removeItem(at: f) }
        }
    }
}
