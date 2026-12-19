import Foundation

public enum Track: String, Codable, Sendable {
    case me, others
}

/// A piece of recognised speech from one track. `start` is seconds from meeting start.
public struct Segment: Equatable, Sendable {
    public let track: Track
    public let start: TimeInterval
    public let text: String
    public let isFinal: Bool

    public init(track: Track, start: TimeInterval, text: String, isFinal: Bool) {
        self.track = track
        self.start = start
        self.text = text
        self.isFinal = isFinal
    }
}

public struct TranscriptLine: Equatable, Sendable {
    public let start: TimeInterval
    public let speaker: String
    public let text: String

    public init(start: TimeInterval, speaker: String, text: String) {
        self.start = start
        self.speaker = speaker
        self.text = text
    }

    /// `[hh:mm:ss] speaker: text`
    public func rendered() -> String {
        let s = max(0, Int(start))
        return String(format: "[%02d:%02d:%02d] ", s / 3600, (s / 60) % 60, s % 60) + "\(speaker): \(text)"
    }
}

/// Merges the two tracks into one ordered transcript.
///
/// Final segments are held for `EchoDeduper.window` seconds after they arrive before they
/// become lines, so that an echo of the others on the user's mic can be dropped whichever
/// track's text arrives first. Lines come out in time order: a held line waits for any
/// earlier-starting line that is still held, since a long sentence arrives seconds after it began.
public struct Transcript: Sendable {
    public let myName: String
    public let othersName: String
    public private(set) var lines: [TranscriptLine] = []
    private var pendingByTrack: [Track: Segment] = [:]
    private var held: [(seg: Segment, arrival: TimeInterval)] = []
    private var recentOthers: [(seg: Segment, arrival: TimeInterval)] = []

    public init(myName: String, othersName: String = "Others") {
        self.myName = myName
        self.othersName = othersName
    }

    /// Text not yet final, at most one per track.
    public var pending: [Segment] {
        [Track.me, .others].compactMap { pendingByTrack[$0] }
    }

    /// Adds a segment that arrived at meeting time `arrival` (default: its start).
    /// Returns lines that became final (usually none: they come out of `flush`).
    public mutating func add(_ s: Segment, arrival: TimeInterval? = nil) -> [TranscriptLine] {
        let arrival = arrival ?? s.start
        if !s.isFinal {
            pendingByTrack[s.track] = s
            return []
        }
        pendingByTrack[s.track] = nil
        // Drop stray punctuation the model sometimes emits on its own or at a line's start.
        let text = String(s.text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars
            .drop { Self.leading.contains($0) || CharacterSet.whitespaces.contains($0) })
        guard text.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return [] }
        let s = Segment(track: s.track, start: s.start, text: text, isFinal: true)
        switch s.track {
        case .others:
            recentOthers.append((s, arrival))
            held.removeAll { $0.seg.track == .me && EchoDeduper.isEcho(me: $0.seg, others: [s]) }
            held.append((s, arrival))
        case .me:
            if !EchoDeduper.isEcho(me: s, others: recentOthers.map(\.seg)) { held.append((s, arrival)) }
        }
        return []
    }

    private static let leading = CharacterSet(charactersIn: ",.;:")

    /// Emits held segments whose echo window has passed at meeting time `now`, in time order.
    public mutating func flush(now: TimeInterval) -> [TranscriptLine] {
        held.sort { $0.seg.start < $1.seg.start }
        let n = held.firstIndex { $0.arrival + EchoDeduper.window > now } ?? held.count
        let ready = held.prefix(n).map(\.seg)
        held.removeFirst(n)
        recentOthers.removeAll { $0.arrival + 2 * EchoDeduper.window < now }
        let out = ready.map {
            TranscriptLine(
                start: $0.start,
                speaker: $0.track == .me ? myName : othersName,
                text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        lines.append(contentsOf: out)
        return out
    }

    /// Emits everything still held (meeting end).
    public mutating func flushAll() -> [TranscriptLine] {
        flush(now: .greatestFiniteMagnitude)
    }
}
