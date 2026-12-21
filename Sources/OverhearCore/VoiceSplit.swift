import Foundation

/// A diarizer turn with a voice embedding of its own (nil when too short to embed).
public struct VoicedTurn: Equatable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let speaker: String
    public let embedding: [Float]?

    public init(start: TimeInterval, end: TimeInterval, speaker: String, embedding: [Float]?) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.embedding = embedding
    }

    var seconds: TimeInterval { end - start }
}

/// Corrects the offline diarizer where it merged people: its clustering decides on a knife's edge
/// (four or five voices from the same meeting depending on tiny sample differences), but each
/// turn's own embedding shows two people plainly (0.7 apart against 0.14 within one person).
public enum VoiceSplit {
    /// Turns this long decide a split; shorter ones are too noisy.
    static let decidingTurn: TimeInterval = 2.0
    /// Each half needs this much speech in deciding turns.
    static let minHalf: TimeInterval = 20
    /// The halves' centres must be at least this far apart (cosine distance).
    static let minDistance: Float = 0.5
    /// A turn this long can move to the voice it clearly sounds like (95 % agree from 1.5 s).
    static let reassignTurn: TimeInterval = 1.5
    /// …when it is this close to that voice…
    static let reassignLimit: Float = 0.5
    /// …and this much closer than to its own.
    static let reassignMargin: Float = 0.15

    /// `nearest` gives no voice farther than this.
    public static let nearestLimit: Float = 0.7

    /// Splits every voice whose deciding turns form two groups far apart, again on each half.
    /// The larger half keeps the id; the other gets a new one ("S1b", "S1c"…). Turns with an
    /// embedding go to the nearer half, turns without stay with the larger. A split voice's
    /// embedding becomes its half's mean; other voices keep theirs.
    public static func split(_ turns: [VoicedTurn], voices: [String: [Float]])
        -> (turns: [SpeakerTurn], voices: [String: [Float]])
    {
        var ids = turns.map(\.speaker)
        var out = voices
        var taken = Set(ids).union(voices.keys)
        var queue = Array(Set(ids)).sorted()
        while let id = queue.popLast() {
            let mine = ids.indices.filter { ids[$0] == id }
            guard let halves = twoGroups(mine.map { turns[$0] }) else { continue }
            let (big, small) = halves.0.seconds >= halves.1.seconds ? (halves.0, halves.1) : (halves.1, halves.0)
            let newID = fresh(id, taken: taken)
            taken.insert(newID)
            for i in mine {
                if let e = turns[i].embedding, distance(e, small.centre) < distance(e, big.centre) { ids[i] = newID }
            }
            out[id] = big.centre
            out[newID] = small.centre
            queue.append(contentsOf: [id, newID])
        }
        reassign(turns, ids: &ids)
        let result = turns.indices.map { SpeakerTurn(start: turns[$0].start, end: turns[$0].end, speaker: ids[$0]) }
        return (result, out)
    }

    /// Moves single turns the diarizer put with the wrong voice: each voice's centre is its
    /// deciding turns' weighted mean, and a long enough turn clearly nearer another centre goes
    /// there.
    private static func reassign(_ turns: [VoicedTurn], ids: inout [String]) {
        var centres: [String: [Float]] = [:]
        for id in Set(ids) {
            let mine = turns.indices.filter { ids[$0] == id && turns[$0].seconds >= decidingTurn }
                .compactMap { i in turns[i].embedding.map { (e: unit($0), w: turns[i].seconds) } }
            if !mine.isEmpty { centres[id] = unit(weightedSum(mine)) }
        }
        let moved = turns.indices.map { i -> String in
            guard turns[i].seconds >= reassignTurn, let e = turns[i].embedding, let own = centres[ids[i]] else { return ids[i] }
            let best = centres.map { (id: $0.key, d: distance(e, $0.value)) }.min { ($0.d, $0.id) < ($1.d, $1.id) }!
            return best.id != ids[i] && best.d < reassignLimit && distance(e, own) - best.d > reassignMargin ? best.id : ids[i]
        }
        ids = moved
    }

    /// The voice nearest to `embedding`, if within `limit`.
    public static func nearest(_ embedding: [Float], in voices: [String: [Float]], limit: Float = nearestLimit) -> String? {
        voices.map { (id: $0.key, d: distance(embedding, $0.value)) }
            .filter { $0.d < limit }
            .min { ($0.d, $0.id) < ($1.d, $1.id) }?.id
    }

    private struct Group {
        var centre: [Float]
        var seconds: TimeInterval
    }

    /// Duration-weighted 2-means over the deciding turns, started from the farthest pair; nil
    /// unless both groups are big enough and far enough apart.
    private static func twoGroups(_ turns: [VoicedTurn]) -> (Group, Group)? {
        let deciding = turns.compactMap { t in t.embedding.map { (e: unit($0), w: t.seconds) } }
            .filter { $0.w >= decidingTurn }
        guard deciding.count >= 2, deciding.reduce(0, { $0 + $1.w }) >= 2 * minHalf else { return nil }
        let mean = unit(weightedSum(deciding))
        let far1 = deciding.max { distance($0.e, mean) < distance($1.e, mean) }!.e
        let far2 = deciding.max { distance($0.e, far1) < distance($1.e, far1) }!.e
        var c = [far1, far2]
        var side = [Int](repeating: 0, count: deciding.count)
        for _ in 0..<20 {
            side = deciding.map { distance($0.e, c[0]) <= distance($0.e, c[1]) ? 0 : 1 }
            let parts = (0..<2).map { k in deciding.indices.filter { side[$0] == k }.map { deciding[$0] } }
            guard parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            let next = parts.map { unit(weightedSum($0)) }
            if next == c { break }
            c = next
        }
        let seconds = (0..<2).map { k in deciding.indices.filter { side[$0] == k }.reduce(0) { $0 + deciding[$1].w } }
        guard seconds.allSatisfy({ $0 >= minHalf }), distance(c[0], c[1]) >= minDistance else { return nil }
        return (Group(centre: c[0], seconds: seconds[0]), Group(centre: c[1], seconds: seconds[1]))
    }

    private static func fresh(_ id: String, taken: Set<String>) -> String {
        for s in "bcdefghijklmnopqrstuvwxyz" where !taken.contains(id + String(s)) { return id + String(s) }
        var n = 2
        while taken.contains("\(id)-\(n)") { n += 1 }
        return "\(id)-\(n)"
    }

    private static func weightedSum(_ xs: [(e: [Float], w: TimeInterval)]) -> [Float] {
        var s = [Float](repeating: 0, count: xs.first?.e.count ?? 0)
        for x in xs { for i in s.indices { s[i] += x.e[i] * Float(x.w) } }
        return s
    }

    private static func unit(_ v: [Float]) -> [Float] {
        let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }

    private static func distance(_ a: [Float], _ b: [Float]) -> Float { VoiceLibrary.distance(a, b) }
}
