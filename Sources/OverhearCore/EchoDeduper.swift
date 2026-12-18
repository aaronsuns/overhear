import Foundation

/// Detects the others' speech picked up again by the user's microphone (speakers, not headphones).
public enum EchoDeduper {
    /// Max distance in seconds between the two segments' starts.
    public static let window: TimeInterval = 3.0
    /// Min word-set Jaccard similarity.
    public static let threshold = 0.6

    public static func isEcho(me: Segment, others: [Segment]) -> Bool {
        let mine = words(me.text)
        guard !mine.isEmpty else { return false }
        return others.contains { o in
            abs(o.start - me.start) <= window && jaccard(mine, words(o.text)) >= threshold
        }
    }

    static func words(_ s: String) -> Set<String> {
        let cleaned = s.lowercased().unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) || $0 == "'" ? Character($0) : " "
        }
        return Set(String(cleaned).split(separator: " ").map(String.init))
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 0 : Double(a.intersection(b).count) / Double(union)
    }
}
