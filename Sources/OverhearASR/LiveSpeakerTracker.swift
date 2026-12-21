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
    /// An unnamed slot is checked again once it has this much more speech, or after `retryAfter`.
    static let moreSpeech = 5.0
    static let retryAfter = 120.0
    /// A turn's own voice is checked once it is this long (shorter stretches match the wrong
    /// voice a third of the time)…
    static let checkFrom = 1.5
    /// …and again each time it has grown this much…
    static let checkEvery = 2.0
    /// …on its last this-many seconds.
    static let checkWindow = 8.0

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
    /// Per unnamed slot: its speech in the ring and the audio time at its last check.
    private var lastTry: [String: (speech: Double, at: Double)] = [:]
    /// Per slot: the turn last checked by voice (its start) and how far.
    private var checked: [String: (start: Double, end: Double)] = [:]
    private var checking = false

    public init(library: VoiceLibrary, myName: String) {
        self.library = library
        self.myName = myName
    }

    /// Loads (and on first use downloads) Sortformer, and the embedder when the library has voices.
    public func load() async throws {
        let models = try await SortformerModels.loadFromHuggingFace(
            config: Self.config, cacheDirectory: ModelStore.sortformerFolder)
        // Turns come from the frames; FluidAudio's own timeline need not keep the meeting.
        var timeline = DiarizerTimelineConfig.sortformerDefault
        timeline.maxStoredFrames = 1_000
        timeline.storeSegments = false
        let d = SortformerDiarizer(config: Self.config, timelineConfig: timeline)
        d.initialize(models: models)
        diarizer = d
        // Without the embedder only naming is lost: the speakers are still told apart.
        if !library.voices.isEmpty {
            let m = OfflineDiarizerManager(config: .default)
            if (try? await m.prepareModels(directory: ModelStore.diarizerFolder)) != nil {
                embedder = Embedder(manager: m)
            }
        }
    }

    public func feed(_ samples: [Float]) async -> [LiveSpeakerEvent] {
        guard let d = diarizer, !samples.isEmpty else { return [] }
        keep(samples)
        var events: [LiveSpeakerEvent] = []
        if let u = try? d.process(samples: samples) { events += took(u.chunkResult) }
        events += await checkVoices()
        if Double(fed) / Self.sampleRate >= nextNaming {
            nextNaming += Self.nameEvery
            events += await nameSlots()
        }
        return events
    }

    public func finish() async -> [LiveSpeakerEvent] {
        guard let d = diarizer else { return [] }
        var events: [LiveSpeakerEvent] = []
        if let u = try? d.finalizeSession() { events += took(u.chunkResult) }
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

    /// The chunk's final frames as turns: final frame by frame, not only once a turn has ended.
    private func took(_ r: DiarizerChunkResult) -> [LiveSpeakerEvent] {
        let t = LiveSpeakers.turns(fromFrames: r.finalizedPredictions, startFrame: r.startFrame,
                                   frameCount: r.finalizedFrameCount, slots: Self.config.numSpeakers,
                                   frameSeconds: Double(Self.config.frameDurationSeconds))
        guard !t.isEmpty else { return [] }
        for x in t {   // merged per slot, as LiveSpeakers does, so the list stays short
            if let i = turns.lastIndex(where: { $0.speaker == x.speaker }), x.start <= turns[i].end + LiveSpeakers.joinGap,
               x.start >= turns[i].start {
                turns[i] = SpeakerTurn(start: turns[i].start, end: max(turns[i].end, x.end), speaker: x.speaker)
            } else {
                turns.append(x)
            }
        }
        return [.turns(t)]
    }

    /// Checks each slot's current turn by its own voice against the library, so a line is named
    /// after who is talking even when the slot is shared (four slots, more people) or unnamed.
    private func checkVoices() async -> [LiveSpeakerEvent] {
        guard let embedder, !checking, !naming else { return [] }
        let from = Double(ringStart) / Self.sampleRate
        let to = Double(ringStart + ring.count) / Self.sampleRate
        var spans: [Range<TimeInterval>] = []
        var slots: [String] = []
        for slot in Set(turns.map(\.speaker)).sorted() {
            guard let t = turns.last(where: { $0.speaker == slot }), t.end - t.start >= Self.checkFrom else { continue }
            if let c = checked[slot], c.start == t.start, t.end - c.end < Self.checkEvery { continue }
            let lo = max(t.start, t.end - Self.checkWindow, from), hi = min(t.end, to)
            guard hi - lo >= Self.checkFrom else { continue }
            checked[slot] = (t.start, t.end)
            spans.append(lo..<hi)
            slots.append(slot)
        }
        guard let first = spans.map(\.lowerBound).min(), let last = spans.map(\.upperBound).max() else { return [] }
        checking = true
        defer { checking = false }
        // Only the audio the spans need, copied before the await (the ring moves on meanwhile).
        let a = Int((first - from) * Self.sampleRate), b = min(ring.count, Int((last - from) * Self.sampleRate) + 1)
        let source = ArrayAudioSampleSource(samples: Array(ring[a..<b]))
        guard let vectors = try? await embedder.embed(source: source, spans: spans.map { ($0.lowerBound - first)..<($0.upperBound - first) })
        else { return [] }
        var candidates = library
        candidates.forget(myName)   // your voice is on the mic track
        var events: [LiveSpeakerEvent] = []
        for ((span, slot), v) in zip(zip(spans, slots), vectors) {
            if let name = candidates.match(["voice": v])["voice"] {
                events.append(.voice(slot: slot, start: span.lowerBound, end: span.upperBound, name: name))
            }
        }
        return events
    }

    /// Compares each unnamed slot with enough speech in the ring against the library.
    private func nameSlots() async -> [LiveSpeakerEvent] {
        guard let embedder, !naming, !checking else { return [] }
        let from = Double(ringStart) / Self.sampleRate
        let to = Double(ringStart + ring.count) / Self.sampleRate
        var spans: [(slot: String, span: Range<TimeInterval>)] = []
        let now = Double(fed) / Self.sampleRate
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
            let speech = mine.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            // A voice that didn't match is checked again only with more speech, or later.
            if let last = lastTry[slot], speech < last.speech + Self.moreSpeech, now < last.at + Self.retryAfter { continue }
            if total >= Self.minSpeech {
                lastTry[slot] = (speech, now)
                spans += chosen.map { (slot, ($0.lowerBound - from)..<($0.upperBound - from)) }
            }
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

/// The span embedder lives as long as the meeting. One embedding runs at a time: naming a slot and checking turns each skip while the other runs.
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
