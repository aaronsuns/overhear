import Foundation

/// Scores a transcript against a known script: how many words came out wrong, and how many lines
/// went to the right speaker. Used by the speaking quality test (overhear-probe quality).
public enum QualityScore {
    /// Lowercased words without punctuation; a hyphen splits a word.
    public static func words(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    /// Substitutions, insertions and deletions needed to turn the reference into the hypothesis,
    /// over the reference's word count (0 when both are empty).
    public static func wordErrorRate(reference: String, hypothesis: String) -> Double {
        let r = words(reference), h = words(hypothesis)
        if r.isEmpty { return h.isEmpty ? 0 : 1 }
        var prev = Array(0...h.count)
        for i in 1...r.count {
            var cur = [i] + Array(repeating: 0, count: h.count)
            for j in stride(from: 1, through: h.count, by: 1) {
                cur[j] = r[i - 1] == h[j - 1] ? prev[j - 1] : 1 + min(prev[j - 1], prev[j], cur[j - 1])
            }
            prev = cur
        }
        return Double(prev[h.count]) / Double(r.count)
    }

    /// The share of lines whose label, once mapped, is their true speaker. Each label maps to at
    /// most one speaker and each speaker to at most one label, the pairs that share the most
    /// lines first; a label left unmapped, or no label, is wrong.
    public static func speakerAccuracy(truth: [String], labels: [String?]) -> (accuracy: Double, mapping: [String: String]) {
        guard !truth.isEmpty else { return (1, [:]) }
        var together: [String: [String: Int]] = [:]
        for (t, l) in zip(truth, labels) {
            if let l { together[l, default: [:]][t, default: 0] += 1 }
        }
        let pairs = together.flatMap { l, ts in ts.map { (label: l, speaker: $0.key, n: $0.value) } }
            .sorted { ($0.n, $1.label, $1.speaker) > ($1.n, $0.label, $0.speaker) }
        var mapping: [String: String] = [:]
        var taken = Set<String>()
        for p in pairs where mapping[p.label] == nil && !taken.contains(p.speaker) {
            mapping[p.label] = p.speaker
            taken.insert(p.speaker)
        }
        let right = zip(truth, labels).filter { t, l in l.flatMap { mapping[$0] } == t }.count
        return (Double(right) / Double(truth.count), mapping)
    }

    /// The speaker label of each script line: the label most of its words got, once the
    /// transcript's words are aligned to the script's (matched or misheard words count, missing
    /// ones don't). nil when none of the line's words came out.
    public static func lineLabels(script: [String], transcript: [(speaker: String, text: String)]) -> [String?] {
        let r = script.enumerated().flatMap { i, line in words(line).map { (word: $0, line: i) } }
        let h = transcript.flatMap { l in words(l.text).map { (word: $0, label: l.speaker) } }
        let n = r.count, m = h.count
        var d = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { d[i][0] = i }
        for j in 0...m { d[0][j] = j }
        if n > 0, m > 0 {
            for i in 1...n {
                for j in 1...m {
                    d[i][j] = r[i - 1].word == h[j - 1].word ? d[i - 1][j - 1]
                        : 1 + min(d[i - 1][j - 1], d[i - 1][j], d[i][j - 1])
                }
            }
        }
        var votes = Array(repeating: [String: Int](), count: script.count)
        var i = n, j = m
        while i > 0, j > 0 {
            let same = r[i - 1].word == h[j - 1].word
            if d[i][j] == d[i - 1][j - 1] + (same ? 0 : 1) {
                votes[r[i - 1].line][h[j - 1].label, default: 0] += 1
                i -= 1; j -= 1
            } else if d[i][j] == d[i - 1][j] + 1 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return votes.map { v in v.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
    }
}
