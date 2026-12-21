import Foundation

/// A recognised word with its place in the track, in seconds from meeting start.
public struct TimedWord: Equatable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// What the after-the-meeting pass produced: the lines, the speakers in order, and each
/// others-track voice's embedding under its label ("Speaker 1" or a recognised name).
public struct FinalResult: Sendable, Equatable {
    public let lines: [TranscriptLine]
    public let speakers: [String]
    public let voices: [String: [Float]]

    public init(lines: [TranscriptLine], speakers: [String], voices: [String: [Float]] = [:]) {
        self.lines = lines
        self.speakers = speakers
        self.voices = voices
    }
}

/// A stretch of the others track where the diarizer heard one voice. `speaker` is its own id.
public struct SpeakerTurn: Equatable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let speaker: String

    public init(start: TimeInterval, end: TimeInterval, speaker: String) {
        self.start = start
        self.end = end
        self.speaker = speaker
    }
}

/// Builds the after-the-meeting transcript: words from both tracks, the others' words split
/// by voice into Speaker 1, Speaker 2…, cut into lines, echo dropped, in time order.
public enum FinalTranscript {
    /// A pause this long after a sentence's end starts a new line.
    static let sentencePause: TimeInterval = 1.2
    /// No line runs longer than this.
    static let maxLine: TimeInterval = 30
    /// A word outside every turn takes the nearest turn within this distance.
    static let nearTurn: TimeInterval = 1.0

    /// Joins sub-word tokens into words: a token starting with "▁" or a space starts a new word.
    public static func words(fromTokens tokens: [(token: String, start: TimeInterval, end: TimeInterval)]) -> [TimedWord] {
        var out: [TimedWord] = []
        var boundary = true   // the next piece starts a word
        for t in tokens {
            let piece = t.token.replacingOccurrences(of: "▁", with: "").trimmingCharacters(in: .whitespaces)
            if t.token.hasPrefix("▁") || t.token.hasPrefix(" ") { boundary = true }
            // A token that is only a word boundary (Parakeet spells " 2023" as " ", "2", "0"…).
            guard !piece.isEmpty else { continue }
            if boundary || out.isEmpty {
                out.append(TimedWord(start: t.start, end: t.end, text: piece))
            } else if let last = out.popLast() {
                out.append(TimedWord(start: last.start, end: t.end, text: last.text + piece))
            }
            boundary = false
        }
        return out
    }

    /// `known` names voices the library recognised (diarizer id → name); the rest become
    /// Speaker 1, 2… by first appearance. `voiceIDs` maps each label used back to its id.
    public static func build(me: [TimedWord], others: [TimedWord], turns: [SpeakerTurn], myName: String,
                             known: [String: String] = [:])
        -> (lines: [TranscriptLine], speakers: [String], voiceIDs: [String: String])
    {
        var names: [String: String] = [:]
        var order: [String] = []
        var unnamed = 0
        var previous: String?
        var ids: [String] = others.map { word in
            let id = speaker(of: word, turns: turns) ?? previous ?? turns.first?.speaker ?? "?"
            previous = id
            return id
        }
        ids = snapChanges(ids, words: others, turns: turns)
        let labelled: [(TimedWord, String)] = zip(others, ids).map { word, id in
            if names[id] == nil {
                order.append(id)
                if let k = known[id], k != myName {   // the others track is never you
                    names[id] = k
                } else {
                    unnamed += 1
                    names[id] = "Speaker \(unnamed)"
                }
            }
            return (word, names[id]!)
        }
        let otherLines = cut(labelled)
        let echoSource = otherLines.map { Segment(track: .others, start: $0.start, text: $0.text, isFinal: true) }
        let myLines = withoutEcho(me, others: others).flatMap { cut($0.map { ($0, myName) }) }.filter {
            !EchoDeduper.isEcho(me: Segment(track: .me, start: $0.start, text: $0.text, isFinal: true), others: echoSource)
        }
        let lines = (myLines.map { ($0, 0) } + otherLines.map { ($0, 1) })
            .sorted { ($0.0.start, $0.1) < ($1.0.start, $1.1) }
            .map(\.0)
        let used = Set(otherLines.map(\.speaker))
        let speakers = (myLines.isEmpty ? [] : [myName]) + order.compactMap { names[$0] }.filter(used.contains)
        let voiceIDs = Dictionary(order.filter { used.contains(names[$0]!) }.map { (names[$0]!, $0) }) { a, _ in a }
        return (lines, speakers, voiceIDs)
    }

    /// Echo: this many of my words in a row that the others said at the same moment.
    static let echoRun = 3
    /// How far apart in time a word and its echo may be.
    static let echoDelay: TimeInterval = 1.5

    /// My words with the others' speech heard on my mic taken out, as the stretches between.
    private static func withoutEcho(_ me: [TimedWord], others: [TimedWord]) -> [[TimedWord]] {
        func norm(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains)) }
        // Sorted by time, so each of my words looks only at the others' words near it.
        let heard = others.map { (start: $0.start, text: norm($0.text)) }.sorted { $0.start < $1.start }
        let matched = me.map { w -> Bool in
            let t = norm(w.text)
            guard !t.isEmpty else { return false }
            var lo = 0, hi = heard.count   // first word at or after w.start - echoDelay
            while lo < hi {
                let mid = (lo + hi) / 2
                if heard[mid].start < w.start - echoDelay { lo = mid + 1 } else { hi = mid }
            }
            var i = lo
            while i < heard.count, heard[i].start <= w.start + echoDelay {
                if heard[i].text == t { return true }
                i += 1
            }
            return false
        }
        var groups: [[TimedWord]] = [[]]
        var i = 0
        while i < me.count {
            var j = i
            while j < me.count, matched[j] { j += 1 }
            if j - i >= echoRun {
                groups.append([])          // drop the run; what follows is a new line
                i = j
            } else {
                groups[groups.count - 1].append(contentsOf: me[i..<max(j, i + 1)])
                i = max(j, i + 1)
            }
        }
        return groups.filter { !$0.isEmpty }
    }

    /// A stretch of words with no turn needs this much speech to be told by its voice (shorter
    /// ones match the wrong voice a third of the time).
    public static let minStretch: TimeInterval = 1.5
    /// A pause this long between words without a turn starts a new stretch.
    static let stretchGap: TimeInterval = 0.5

    /// Runs of words that no turn overlaps (the diarizer skips short remarks), each at least
    /// `minStretch` long, for naming by voice. Cut to `audioEnd`: the speech model's timings can
    /// run past the audio, and a span outside it fails the embedding.
    public static func uncoveredStretches(_ words: [TimedWord], turns: [SpeakerTurn],
                                          audioEnd: TimeInterval = .infinity) -> [Range<TimeInterval>] {
        let sortedTurns = turns.sorted { $0.start < $1.start }
        func covered(_ w: TimedWord) -> Bool {
            sortedTurns.contains { min(w.end, $0.end) - max(w.start, $0.start) > 0 }
        }
        var out: [Range<TimeInterval>] = []
        var run: (start: TimeInterval, end: TimeInterval)?
        func close() {
            if let r = run, min(r.end, audioEnd) - r.start >= minStretch { out.append(r.start..<min(r.end, audioEnd)) }
            run = nil
        }
        for w in words.sorted(by: { $0.start < $1.start }) {
            if covered(w) { close(); continue }
            if let r = run, w.start - r.end < stretchGap {
                run = (r.start, max(r.end, w.end))
            } else {
                close()
                run = (w.start, w.end)
            }
        }
        close()
        return out
    }

    /// How many words a change of speaker may move.
    static let snapReach = 2
    /// A word may move to a speaker whose turn edge is this close to it.
    static let edgeSlack: TimeInterval = 0.4
    /// A sentence end before a break counts as this much extra pause.
    static let sentenceBonus: TimeInterval = 0.6
    /// A change moves only to a break this much better than where the diarizer put it.
    static let snapMargin: TimeInterval = 0.15

    /// Moves each change of speaker to the best break within `snapReach` words: the longest pause,
    /// a sentence end counting extra. The diarizer's turn edges are a few tenths of a second off,
    /// which puts a word on the wrong side ("…the PRs. Great," / "great. I merged…"). Only words
    /// within `edgeSlack` of the other speaker's turn may move.
    static func snapChanges(_ ids: [String], words: [TimedWord], turns: [SpeakerTurn]) -> [String] {
        var out = ids
        func near(_ w: TimedWord, _ id: String) -> Bool {
            turns.contains { $0.speaker == id && max($0.start - w.end, w.start - $0.end) <= edgeSlack }
        }
        func endsSentence(_ w: TimedWord) -> Bool { w.text.last.map { ".?!".contains($0) } ?? false }
        func score(_ j: Int) -> TimeInterval {
            words[j].start - words[j - 1].end + (endsSentence(words[j - 1]) ? sentenceBonus : 0)
        }
        var i = 1
        while i < out.count {
            let a = out[i - 1], b = out[i]
            // A change right after a sentence end is already at a break ("…do it?" / "Yes.").
            guard a != b, !endsSentence(words[i - 1]) else { i += 1; continue }
            // A cut at j: words before j are a's, from j on b's. Each keeps at least one word.
            var lo = i
            while lo - 1 >= 1, i - (lo - 1) <= snapReach, out[lo - 2] == a, near(words[lo - 1], b) { lo -= 1 }
            var hi = i
            while hi + 1 < out.count, (hi + 1) - i <= snapReach, out[hi + 1] == b, near(words[hi], a) { hi += 1 }
            var best = (lo...hi).max { (score($0), $0 == i ? 1 : 0) < (score($1), $1 == i ? 1 : 0) }!
            if score(best) < score(i) + snapMargin { best = i }
            for k in min(best, i)..<max(best, i) { out[k] = best < i ? b : a }
            i = max(best, i) + 1
        }
        return out
    }

    /// The turn that overlaps the word most; else the nearest one within `nearTurn`.
    private static func speaker(of w: TimedWord, turns: [SpeakerTurn]) -> String? {
        var best: (overlap: TimeInterval, id: String)?
        for t in turns {
            let o = min(w.end, t.end) - max(w.start, t.start)
            if o > 0, o > (best?.overlap ?? 0) { best = (o, t.speaker) }
        }
        if let b = best { return b.id }
        var near: (gap: TimeInterval, id: String)?
        for t in turns {
            let gap = max(t.start - w.end, w.start - t.end)
            if gap <= nearTurn, gap < (near?.gap ?? .infinity) { near = (gap, t.speaker) }
        }
        return near?.id
    }

    /// Cuts labelled words into lines: on a change of speaker, at a sentence end followed by a
    /// pause, or when a line gets too long.
    private static func cut(_ words: [(TimedWord, String)]) -> [TranscriptLine] {
        var out: [TranscriptLine] = []
        var current: [TimedWord] = []
        var who = ""
        func close() {
            guard let first = current.first else { return }
            out.append(TranscriptLine(start: first.start, speaker: who, text: current.map(\.text).joined(separator: " ")))
            current = []
        }
        for (w, name) in words {
            if let last = current.last, let first = current.first {
                let sentenceEnd = last.text.last.map { ".?!".contains($0) } ?? false
                if name != who || (sentenceEnd && w.start - last.end >= sentencePause) || w.start - first.start >= maxLine {
                    close()
                }
            }
            who = name
            current.append(w)
        }
        close()
        return out
    }
}
