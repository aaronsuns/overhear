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

    /// Applies `names` (current label → typed name). A blank name leaves the label as it is;
    /// a name that cannot be a speaker throws before anything is changed. Every voice that
    /// ends up with a real name is learned (again) from this meeting.
    public static func apply(transcript: URL, names: [String: String], library: inout VoiceLibrary,
                             voicesFolder: URL = VoiceLibrary.meetingsFolder) throws {
        let voicesURL = MeetingVoices.url(for: transcript, in: voicesFolder)
        var voices = MeetingVoices.load(voicesURL)
        var renames: [String: String] = [:]
        for (label, typed) in names {
            let name = typed.trimmingCharacters(in: .whitespaces)
            if name.isEmpty || name == label { continue }
            guard VoiceLibrary.isValidName(name) else { throw InvalidName(name: name) }
            renames[label] = name
        }
        if !renames.isEmpty {
            try MeetingFile.renameSpeakers(url: transcript, renames)
            for i in voices.indices { voices[i].label = renames[voices[i].label] ?? voices[i].label }
            try MeetingVoices.save(voices, to: voicesURL)
        }
        let stem = transcript.deletingPathExtension().lastPathComponent
        for v in voices where !isPlaceholder(v.label) {
            library.learn(name: v.label, source: "\(stem)/\(v.id)", embedding: v.embedding)
        }
    }

    /// Removes saved meeting voices whose transcript is gone or that are older than `keepDays`.
    public static func sweep(outputFolder: URL, voicesFolder: URL = VoiceLibrary.meetingsFolder, keepDays: Int = 30,
                             now: Date = Date()) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: voicesFolder, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? []
        for f in files where f.pathExtension == "json" {
            let transcript = outputFolder.appendingPathComponent(f.deletingPathExtension().lastPathComponent + ".md")
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if !fm.fileExists(atPath: transcript.path) || now.timeIntervalSince(date) > Double(keepDays) * 86_400 {
                try? fm.removeItem(at: f)
            }
        }
    }
}
