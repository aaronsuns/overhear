import Foundation

/// Who spoke when on the others track during the meeting, from the live diarizer, and the
/// labels its lines get: `Speaker 1`, `Speaker 2`… or a name the voice library recognised.
public struct LiveSpeakers: Sendable {
    /// A line outside every turn takes the nearest turn within this distance.
    static let nearTurn: TimeInterval = 1.0

    private var turns: [SpeakerTurn] = []   // in time order of start
    private var names: [String: String] = [:]
    private var numbers: [String: Int] = [:]
    private var lastNumber = 0

    public init() {}

    /// Finished turns from the diarizer; `speaker` is its slot.
    public mutating func add(_ new: [SpeakerTurn]) {
        guard !new.isEmpty else { return }
        turns.append(contentsOf: new)
        turns.sort { $0.start < $1.start }
    }

    public mutating func name(slot: String, as name: String) {
        names[slot] = name
    }

    /// The label of the voice heard most between `start` and `end`; nil when none was heard.
    /// A slot gets its `Speaker N` number the first time it labels a line.
    public mutating func label(start: TimeInterval, end: TimeInterval) -> String? {
        guard let slot = slot(start: start, end: end) else { return nil }
        if let n = names[slot] { return n }
        if numbers[slot] == nil {
            lastNumber += 1
            numbers[slot] = lastNumber
        }
        return "Speaker \(numbers[slot]!)"
    }

    private func slot(start: TimeInterval, end: TimeInterval) -> String? {
        // Only turns that start before the line's end (plus the near distance) can matter.
        var hi = turns.count
        var lo = 0
        while lo < hi {
            let mid = (lo + hi) / 2
            if turns[mid].start <= end + Self.nearTurn { lo = mid + 1 } else { hi = mid }
        }
        var overlap: [String: TimeInterval] = [:]
        var near: (gap: TimeInterval, slot: String)?
        for t in turns[..<lo].reversed() {
            let o = min(end, t.end) - max(start, t.start)
            if o > 0 {
                overlap[t.speaker, default: 0] += o
            } else {
                let gap = max(t.start - end, start - t.end)
                if gap <= Self.nearTurn, gap < (near?.gap ?? .infinity) { near = (gap, t.speaker) }
            }
            // Turns are short; one that ended long before the line can't overlap it. Stop
            // scanning once far enough back (turns can be long, so allow a generous margin).
            if t.start < start - 600 { break }
        }
        if let best = overlap.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { return best.key }
        return near?.slot
    }
}

/// What the live speaker tracker reports: finished turns (speaker = slot), or a slot it
/// recognised as a named voice.
public enum LiveSpeakerEvent: Sendable, Equatable {
    case turns([SpeakerTurn])
    case named(slot: String, name: String)
}

/// Tells the voices on the others track apart while the meeting is recorded. Fed the same
/// 16 kHz mono audio as the live transcriber, in order, from the meeting's start.
public protocol SpeakerTracking: Sendable {
    func feed(_ samples: [Float]) async -> [LiveSpeakerEvent]
    /// The rest of the turns at the end of the meeting; frees the models.
    func finish() async -> [LiveSpeakerEvent]
}
