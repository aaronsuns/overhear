import Foundation

/// What the calendar says about a meeting.
public struct MeetingEvent: Equatable, Sendable {
    public var title: String
    public var attendees: [String]

    public init(title: String, attendees: [String]) {
        self.title = title
        self.attendees = attendees
    }
}

/// Completes the names in a finished meeting from its calendar event.
public enum MeetingNames {
    /// A one-word speaker name (as typed when naming a voice, "Anna") becomes the full name of
    /// the only attendee with that first name ("Anna Berg"), in this meeting's lines, speaker list
    /// and voices. The voice library keeps its own name: one invitation is weak evidence, and
    /// every meeting completes the name again. Placeholders, my own name, and full names already
    /// used by a speaker or by another `known` voice are left alone.
    public static func complete(_ r: FinalResult, attendees: [String], myName: String, known: [String] = [])
        -> (result: FinalResult, renames: [String: String])
    {
        func key(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let me = key(myName.trimmingCharacters(in: .whitespaces))
        let used = Set((r.speakers + known).map(key))
        let attendees = attendees.map(SpeakerNaming.displayName)
        var renames: [String: String] = [:]
        for label in r.speakers where !SpeakerNaming.isPlaceholder(label) && key(label) != me {
            guard !label.contains(where: \.isWhitespace) else { continue }
            let matches = attendees.filter { $0.split(separator: " ").first.map { key(String($0)) } == key(label) }
            guard matches.count == 1, let full = matches.first, full != label, key(full) != me,
                  !used.contains(key(full)), !renames.values.contains(full) else { continue }
            renames[label] = full
        }
        guard !renames.isEmpty else { return (r, [:]) }
        let lines = r.lines.map { TranscriptLine(start: $0.start, speaker: renames[$0.speaker] ?? $0.speaker, text: $0.text) }
        let voices = Dictionary(r.voices.map { (renames[$0.key] ?? $0.key, $0.value) }) { a, _ in a }
        return (FinalResult(lines: lines, speakers: r.speakers.map { renames[$0] ?? $0 }, voices: voices), renames)
    }
}
