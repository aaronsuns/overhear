import Foundation

/// Who spoke when on the others track during the meeting, from the live diarizer, and the
/// labels its lines get: `Speaker 1`, `Speaker 2`… or a name the voice library recognised.
public struct LiveSpeakers: Sendable {
    /// A line outside every turn takes the nearest turn within this distance.
    static let nearTurn: TimeInterval = 1.0
    /// Pieces of one voice this close together are one turn.
    public static let joinGap: TimeInterval = 0.2

    /// Each slot's turns, in time order and not overlapping.
    private var bySlot: [String: [SpeakerTurn]] = [:]
    private var names: [String: String] = [:]
    private var numbers: [String: Int] = [:]
    private var lastNumber = 0
    /// Stretches whose voice matched a named voice, newest last.
    private var voiced: [(slot: String, start: TimeInterval, end: TimeInterval, name: String)] = []
    /// A voice match decides a line it covers at least this share of.
    static let voiceShare = 0.3
    static let maxVoiced = 500

    public init() {}

    /// How many turns are kept (adjacent pieces are merged).
    public var turnCount: Int { bySlot.values.reduce(0) { $0 + $1.count } }

    /// Turns from the diarizer, in the order it gives them; `speaker` is its slot.
    public mutating func add(_ new: [SpeakerTurn]) {
        for t in new {
            var list = bySlot[t.speaker, default: []]
            if let last = list.last, t.start <= last.end + Self.joinGap, t.start >= last.start {
                list[list.count - 1] = SpeakerTurn(start: last.start, end: max(last.end, t.end), speaker: t.speaker)
            } else {
                list.append(t)
                if list.count > 1, list[list.count - 2].start > t.start { list.sort { $0.start < $1.start } }
            }
            bySlot[t.speaker] = list
        }
    }

    /// Names a slot. Returns the `Speaker N` label its earlier lines got, if it had one, so the
    /// caller can rename those lines.
    @discardableResult
    public mutating func name(slot: String, as name: String) -> String? {
        names[slot] = name
        return numbers[slot].map { "Speaker \($0)" }
    }

    /// A stretch of `slot`'s turn whose own voice matched `name` in the voice library. On that
    /// slot's lines it beats the slot's name: a slot can hold two people (the live diarizer has
    /// four slots).
    public mutating func voice(slot: String, start: TimeInterval, end: TimeInterval, name: String) {
        voiced.append((slot, start, end, name))
        if voiced.count > Self.maxVoiced { voiced.removeFirst(voiced.count - Self.maxVoiced) }
    }

    /// The label of the voice heard most between `start` and `end`; nil when none was heard.
    /// A slot gets its `Speaker N` number the first time it labels a line.
    public mutating func label(start: TimeInterval, end: TimeInterval) -> String? {
        guard let slot = slot(start: start, end: end) else { return nil }
        // The slot's voice match covering most of the line, the newest on a tie. Another slot's
        // match doesn't count: its window can reach into this voice's line at a handover.
        var best: (overlap: TimeInterval, name: String)?
        for v in voiced where v.slot == slot {
            let o = min(end, v.end) - max(start, v.start)
            if o >= Self.voiceShare * (end - start), o > 0, o >= (best?.overlap ?? 0) { best = (o, v.name) }
        }
        if let b = best { return b.name }
        if let n = names[slot] { return n }
        if numbers[slot] == nil {
            lastNumber += 1
            numbers[slot] = lastNumber
        }
        return "Speaker \(numbers[slot]!)"
    }

    private func slot(start: TimeInterval, end: TimeInterval) -> String? {
        var overlap: [String: TimeInterval] = [:]
        var near: (gap: TimeInterval, slot: String)?
        for (slot, list) in bySlot {
            // Last turn starting before the line's end plus the near distance; walk back from it.
            var lo = 0, hi = list.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if list[mid].start <= end + Self.nearTurn { lo = mid + 1 } else { hi = mid }
            }
            var i = lo - 1
            while i >= 0, list[i].end >= start - Self.nearTurn {
                let t = list[i]
                let o = min(end, t.end) - max(start, t.start)
                if o > 0 {
                    overlap[slot, default: 0] += o
                } else {
                    let gap = max(t.start - end, start - t.end)
                    if gap < (near?.gap ?? .infinity) || (gap == near?.gap && slot < near!.slot) { near = (gap, slot) }
                }
                i -= 1
            }
        }
        if let best = overlap.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { return best.key }
        return near?.slot
    }

    /// Turns from one chunk of frame-wise speaker probabilities (`frameCount` × `slots`,
    /// row by row): a run of frames above `threshold` is a turn. Each frame is final when the
    /// diarizer reports it, so a turn shows up while the person is still speaking.
    public static func turns(fromFrames p: [Float], startFrame: Int, frameCount: Int, slots: Int,
                             frameSeconds: Double, threshold: Float = 0.5) -> [SpeakerTurn] {
        var out: [SpeakerTurn] = []
        for s in 0..<slots {
            var runStart: Int?
            for f in 0...frameCount {
                let on = f < frameCount && f * slots + s < p.count && p[f * slots + s] > threshold
                if on, runStart == nil { runStart = f }
                if !on, let r = runStart {
                    out.append(SpeakerTurn(start: Double(startFrame + r) * frameSeconds,
                                           end: Double(startFrame + f) * frameSeconds, speaker: String(s)))
                    runStart = nil
                }
            }
        }
        return out.sorted { ($0.start, $0.speaker) < ($1.start, $1.speaker) }
    }
}

/// What the live speaker tracker reports: finished turns (speaker = slot), or a slot it
/// recognised as a named voice.
public enum LiveSpeakerEvent: Sendable, Equatable {
    case turns([SpeakerTurn])
    case named(slot: String, name: String)
    /// A stretch of a slot's turn whose own voice matched a named voice.
    case voice(slot: String, start: TimeInterval, end: TimeInterval, name: String)
}

/// Tells the voices on the others track apart while the meeting is recorded. Fed the same
/// 16 kHz mono audio as the live transcriber, in order, from the meeting's start.
public protocol SpeakerTracking: Sendable {
    func feed(_ samples: [Float]) async -> [LiveSpeakerEvent]
    /// The rest of the turns at the end of the meeting; frees the models.
    func finish() async -> [LiveSpeakerEvent]
}
