import Foundation

/// The voices the user has named, so later meetings can label them by name.
///
/// Each name keeps a few voice embeddings (from the after-the-meeting diarizer, one per
/// meeting it was named in). A speaker in a new meeting gets a name when its embedding is
/// close enough to one of that name's samples. Stored only on this Mac.
public struct VoiceLibrary: Codable, Equatable, Sendable {
    public struct Sample: Codable, Equatable, Sendable {
        /// Where it was learned: "`<meeting file stem>/<speaker label>`".
        public var source: String
        public var embedding: [Float]
    }

    public struct Voice: Codable, Equatable, Sendable {
        public var name: String
        public var samples: [Sample]
    }

    public var voices: [Voice] = []

    public init() {}

    /// Cosine distance under which a speaker counts as a named voice. Built-in macOS voices
    /// measure 0.04–0.11 against themselves and at least 0.46 against each other.
    public static let matchDistance: Float = 0.4
    /// Samples kept per name; the oldest goes first.
    public static let maxSamples = 10

    /// 0 when the two point the same way, 1 when unrelated.
    public static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return 1 }
        return 1 - dot / (na.squareRoot() * nb.squareRoot())
    }

    /// Names for the voices of one meeting (diarizer id → embedding), as id → name. The
    /// closest pairs are settled first and each name is given to one voice at most.
    public func match(_ meeting: [String: [Float]]) -> [String: String] {
        var pairs: [(d: Float, id: String, name: String)] = []
        for (id, e) in meeting {
            for v in voices {
                let d = v.samples.map { Self.distance(e, $0.embedding) }.min() ?? 1
                if d < Self.matchDistance { pairs.append((d, id, v.name)) }
            }
        }
        pairs.sort { ($0.d, $0.id, $0.name) < ($1.d, $1.id, $1.name) }
        var out: [String: String] = [:]
        var taken = Set<String>()
        for p in pairs where out[p.id] == nil && !taken.contains(p.name) {
            out[p.id] = p.name
            taken.insert(p.name)
        }
        return out
    }

    /// Adds a sample to `name`. A sample from the same `source` is taken off whichever name
    /// had it, so naming a speaker again moves it rather than keeping it twice.
    public mutating func learn(name: String, source: String, embedding: [Float]) {
        for i in voices.indices { voices[i].samples.removeAll { $0.source == source } }
        let sample = Sample(source: source, embedding: embedding)
        if let i = voices.firstIndex(where: { $0.name == name }) {
            voices[i].samples.append(sample)
            if voices[i].samples.count > Self.maxSamples {
                voices[i].samples.removeFirst(voices[i].samples.count - Self.maxSamples)
            }
        } else {
            voices.append(Voice(name: name, samples: [sample]))
        }
        voices.removeAll { $0.samples.isEmpty }
    }

    /// Takes back the sample learned from `source` (a speaker that was named wrongly).
    public mutating func unlearn(source: String) {
        for i in voices.indices { voices[i].samples.removeAll { $0.source == source } }
        voices.removeAll { $0.samples.isEmpty }
    }

    /// Gives `old`'s samples to `new` (a short name becoming the full one), joining `new` if it
    /// already has samples; the newest are kept.
    public mutating func rename(_ old: String, to new: String) {
        guard old != new, let i = voices.firstIndex(where: { $0.name == old }) else { return }
        let samples = voices.remove(at: i).samples
        if let j = voices.firstIndex(where: { $0.name == new }) {
            voices[j].samples.append(contentsOf: samples)
            if voices[j].samples.count > Self.maxSamples {
                voices[j].samples.removeFirst(voices[j].samples.count - Self.maxSamples)
            }
        } else {
            voices.append(Voice(name: new, samples: samples))
        }
    }

    public mutating func forget(_ name: String) {
        voices.removeAll { $0.name == name }
    }

    /// A name that fits a transcript line's speaker field.
    public static func isValidName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !name.contains(":") && !name.contains(where: \.isNewline)
    }

    static var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("overhear", isDirectory: true)
    }

    public static var defaultURL: URL { appSupport.appendingPathComponent("voices.json") }
    /// Where each meeting's voices are kept, for naming them afterwards.
    public static var meetingsFolder: URL { appSupport.appendingPathComponent("voices", isDirectory: true) }

    /// An empty library when the file is missing or unreadable. An unreadable file is moved
    /// aside (`voices.json.unreadable-<time>`) rather than overwritten by the next save.
    public static func load(from url: URL = defaultURL) -> VoiceLibrary {
        guard let data = try? Data(contentsOf: url) else { return VoiceLibrary() }
        if let l = try? JSONDecoder().decode(VoiceLibrary.self, from: data) { return l }
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).unreadable-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: aside)
        return VoiceLibrary()
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// One voice of a meeting, kept after the pass so it can be named. `id` is its label when the
/// pass wrote it and never changes; `label` is what the transcript calls it now.
public struct MeetingVoice: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var embedding: [Float]

    public init(id: String, label: String, embedding: [Float]) {
        self.id = id
        self.label = label
        self.embedding = embedding
    }
}

/// Each meeting's voices, in `<folder>/<transcript stem>.json`.
public enum MeetingVoices {
    public static func url(for transcript: URL, in folder: URL = VoiceLibrary.meetingsFolder) -> URL {
        folder.appendingPathComponent(transcript.deletingPathExtension().lastPathComponent + ".json")
    }

    /// Empty when the file is missing or unreadable.
    public static func load(_ url: URL) -> [MeetingVoice] {
        guard let data = try? Data(contentsOf: url),
              let v = try? JSONDecoder().decode([MeetingVoice].self, from: data) else { return [] }
        return v
    }

    public static func save(_ voices: [MeetingVoice], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(voices).write(to: url, options: .atomic)
    }
}
