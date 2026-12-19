import FluidAudio
import Foundation
import OverhearCore

/// Live speaker separation for the others track: FluidAudio's streaming Sortformer (four
/// speaker slots, about 2.6 s behind), and every 20 s of audio a check of the unnamed slots
/// against the voice library with the offline diarizer's span embedder.
public actor LiveSpeakerTracker: SpeakerTracking {
    /// 2 s chunks: under 3 % of real time on an M1 Pro, where the 0.5 s variants took 18 %.
    static let config = SortformerConfig.efficientV2_1
    static let sampleRate = 16_000.0
    /// Audio kept for naming voices.
    static let ringSeconds = 180.0
    static let nameEvery = 20.0
    /// Speech a slot needs in the ring before it is compared with the library.
    static let minSpeech = 4.0
    /// At most this much of a slot's speech is embedded, from its longest turns.
    static let maxSpeech = 15.0
    static let minSpan = 1.0

    private let library: VoiceLibrary
    private let myName: String
    private var diarizer: SortformerDiarizer?
    private var embedder: Embedder?
    private var ring: [Float] = []
    private var ringStart = 0            // sample index of ring[0]
    private var fed = 0                  // samples fed so far
    private var turns: [SpeakerTurn] = []
    private var named: [String: String] = [:]
    private var nextNaming = nameEvery
    private var naming = false

    public init(library: VoiceLibrary, myName: String) {
        self.library = library
        self.myName = myName
    }

    /// Loads (and on first use downloads) Sortformer, and the embedder when the library has voices.
    public func load() async throws {
        let models = try await SortformerModels.loadFromHuggingFace(
            config: Self.config, cacheDirectory: ModelStore.sortformerFolder)
        let d = SortformerDiarizer(config: Self.config)
        d.initialize(models: models)
        diarizer = d
        if !library.voices.isEmpty {
            let m = OfflineDiarizerManager(config: .default)
            try await m.prepareModels(directory: ModelStore.diarizerFolder)
            embedder = Embedder(manager: m)
        }
    }

    public func feed(_ samples: [Float]) async -> [LiveSpeakerEvent] {
        guard let d = diarizer, !samples.isEmpty else { return [] }
        keep(samples)
        var events: [LiveSpeakerEvent] = []
        if let u = try? d.process(samples: samples) { events += took(u.finalizedSegments) }
        if Double(fed) / Self.sampleRate >= nextNaming {
            nextNaming += Self.nameEvery
            events += await nameSlots()
        }
        return events
    }

    public func finish() async -> [LiveSpeakerEvent] {
        guard let d = diarizer else { return [] }
        var events: [LiveSpeakerEvent] = []
        if let u = try? d.finalizeSession() { events += took(u.finalizedSegments) }
        events += await nameSlots()
        d.cleanup()
        diarizer = nil
        embedder = nil
        ring = []
        return events
    }

    private func keep(_ samples: [Float]) {
        ring.append(contentsOf: samples)
        fed += samples.count
        let excess = ring.count - Int(Self.ringSeconds * Self.sampleRate)
        if excess > Int(Self.sampleRate * 10) {   // trim in steps, not on every feed
            ring.removeFirst(excess)
            ringStart += excess
            let from = Double(ringStart) / Self.sampleRate
            turns.removeAll { $0.end <= from }
        }
    }

    private func took(_ segments: [DiarizerSegment]) -> [LiveSpeakerEvent] {
        let t = segments.map {
            SpeakerTurn(start: Double($0.startTime), end: Double($0.endTime), speaker: String($0.speakerIndex))
        }
        guard !t.isEmpty else { return [] }
        turns.append(contentsOf: t)
        return [.turns(t)]
    }

    /// Compares each unnamed slot with enough speech in the ring against the library.
    private func nameSlots() async -> [LiveSpeakerEvent] {
        guard let embedder, !naming else { return [] }
        let from = Double(ringStart) / Self.sampleRate
        let to = Double(ringStart + ring.count) / Self.sampleRate
        var spans: [(slot: String, span: Range<TimeInterval>)] = []
        for slot in Set(turns.map(\.speaker)).subtracting(named.keys).sorted() {
            var mine: [Range<TimeInterval>] = []
            for t in turns where t.speaker == slot {
                let lo = max(t.start, from), hi = min(t.end, to)
                if hi - lo >= Self.minSpan { mine.append(lo..<hi) }
            }
            mine.sort { $0.upperBound - $0.lowerBound > $1.upperBound - $1.lowerBound }
            var total = 0.0
            var chosen: [Range<TimeInterval>] = []
            for r in mine where total < Self.maxSpeech {
                chosen.append(r)
                total += r.upperBound - r.lowerBound
            }
            if total >= Self.minSpeech { spans += chosen.map { (slot, ($0.lowerBound - from)..<($0.upperBound - from)) } }
        }
        guard !spans.isEmpty else { return [] }
        naming = true
        defer { naming = false }
        let source = ArrayAudioSampleSource(samples: ring)
        guard let vectors = try? await embedder.embed(source: source, spans: spans.map(\.span)) else { return [] }
        var bySlot: [String: [Float]] = [:]
        for (i, s) in spans.enumerated() {
            let v = Self.normalised(vectors[i])
            bySlot[s.slot] = zip(bySlot[s.slot] ?? [Float](repeating: 0, count: v.count), v).map { $0 + $1 }
        }
        // A name is given once per meeting, and never your own: your voice is on the mic track.
        var candidates = library
        for n in Array(named.values) + [myName] { candidates.forget(n) }
        var events: [LiveSpeakerEvent] = []
        for (slot, name) in candidates.match(bySlot).sorted(by: { $0.key < $1.key }) {
            named[slot] = name
            events.append(.named(slot: slot, name: name))
        }
        return events
    }

    static func normalised(_ v: [Float]) -> [Float] {
        let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }
}

/// The span embedder lives as long as the meeting. The actor runs one naming at a time.
private final class Embedder: @unchecked Sendable {
    let manager: OfflineDiarizerManager
    init(manager: OfflineDiarizerManager) { self.manager = manager }

    func embed(source: ArrayAudioSampleSource, spans: [Range<TimeInterval>]) async throws -> [[Float]] {
        try await manager.embedSpans(audioSource: source, spans: spans)
    }
}

extension ModelStore {
    /// Sortformer streaming diarizer (NVIDIA Open Model License).
    public static var sortformerFolder: URL { folder.appendingPathComponent("sortformer", isDirectory: true) }
}
