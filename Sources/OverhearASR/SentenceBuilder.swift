import Foundation

/// Builds sentences from the model's word pieces as they stream in.
///
/// A piece that starts with "▁" or a space begins a new word; any other piece continues the
/// current word, even when it arrives in a later batch. A sentence ends at . ? ! or when a new
/// word starts after a pause.
struct SentenceBuilder {
    struct Sentence: Equatable {
        var start: TimeInterval
        var text: String
    }

    /// A pause this long before a new word ends the sentence even without punctuation.
    static let pauseSeconds: TimeInterval = 1.2

    private var words: [String] = []
    private var start: TimeInterval = 0
    private var lastEnd: TimeInterval = 0

    /// The unfinished sentence, or nil when there is none.
    var pendingText: String? { words.isEmpty ? nil : words.joined(separator: " ") }
    var pendingStart: TimeInterval? { words.isEmpty ? nil : start }

    /// Adds one piece; returns the sentences it finished (usually none).
    mutating func add(token: String, start t0: TimeInterval, end t1: TimeInterval) -> [Sentence] {
        if token.isEmpty || token == "<blank>" || token == "<pad>" { return [] }
        var done: [Sentence] = []
        let newWord = token.hasPrefix("▁") || token.hasPrefix(" ")
        let piece = newWord ? String(token.drop { $0 == "▁" || $0 == " " }) : token
        if newWord || words.isEmpty {
            if !words.isEmpty, t0 - lastEnd >= Self.pauseSeconds { done += flush() }
            if piece.isEmpty { lastEnd = t1; return done }
            if words.isEmpty { start = t0 }
            words.append(piece)
        } else {
            words[words.count - 1] += piece
        }
        lastEnd = t1
        if let c = words.last?.last, ".?!".contains(c) { done += flush() }
        return done
    }

    /// Ends the unfinished sentence, if any.
    mutating func flush() -> [Sentence] {
        guard let text = pendingText else { return [] }
        let s = Sentence(start: start, text: text)
        words.removeAll()
        return [s]
    }
}
