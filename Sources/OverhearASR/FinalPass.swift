import FluidAudio
import Foundation
import OverhearCore

/// The after-the-meeting pass: transcribes each track again with Parakeet TDT v3 (batch,
/// better than live) and separates the voices on the others track with FluidAudio's offline
/// diarizer (pyannote community-1), then builds the final lines.
public actor FinalPass {
    public static let modelName = "parakeet-tdt-0.6b-v3"

    private var asr: AsrManager?

    /// Diarizer settings; `.default` unless measuring.
    private let diarizerConfig: OfflineDiarizerConfig

    public init(clusteringThreshold: Double? = nil) {
        var c = OfflineDiarizerConfig.default
        if let t = clusteringThreshold { c.clustering.threshold = t }
        diarizerConfig = c
    }

    /// Loads (and on first use downloads) the speech model. The diarizer is loaded per run.
    public func load() async throws {
        guard asr == nil else { return }
        let models = try await ModelStore.loadParakeetV3 { _ in }
        let m = AsrManager(config: .default)
        try await m.loadModels(models)
        asr = m
    }

    /// Frees the speech model's memory; `load` brings it back.
    public func unload() async {
        await asr?.cleanup()
        asr = nil
    }

    /// Either track may be missing (nil or no file); a missing track adds no lines. Voices the
    /// library knows are labelled by name.
    public func run(me: URL?, others: URL?, myName: String, library: VoiceLibrary = VoiceLibrary()) async throws
        -> FinalResult
    {
        try await load()
        let meWords = try await words(me)
        let otherWords = try await words(others)
        var d: (turns: [SpeakerTurn], voices: [String: [Float]]) = ([], [:])
        if let others, !otherWords.isEmpty { d = try await voices(others, words: otherWords) }
        let r = FinalTranscript.build(me: meWords, others: otherWords, turns: d.turns, myName: myName,
                                      known: library.match(d.voices))
        return FinalResult(lines: r.lines, speakers: r.speakers, voices: r.voiceIDs.compactMapValues { d.voices[$0] })
    }

    /// Who spoke when on one track, with the diarizer's own speaker ids, and each voice's
    /// embedding (256 numbers, not normalised) under the same id.
    public func diarize(_ url: URL) async throws -> (turns: [SpeakerTurn], voices: [String: [Float]]) {
        try await voices(url, words: [])
    }

    /// Turns this short get no embedding of their own.
    static let embeddableTurn: TimeInterval = 1.0

    /// The diarizer's turns, corrected: voices it merged are split apart by each turn's own
    /// embedding, and stretches of `words` it left without a turn go to the nearest voice.
    private func voices(_ url: URL, words: [TimedWord]) async throws
        -> (turns: [SpeakerTurn], voices: [String: [Float]])
    {
        // Not Sendable, so it lives only for this call (which also frees it between meetings).
        let d = OfflineDiarizerManager(config: diarizerConfig)
        try await d.prepareModels(directory: ModelStore.diarizerFolder)
        // On disk rather than in memory: a long meeting is hundreds of MB of samples.
        let (source, _) = try AudioSourceFactory().makeDiskBackedSource(
            from: url, targetSampleRate: diarizerConfig.segmentation.sampleRate)
        defer { source.cleanup() }
        let r = try await d.process(audioSource: source, audioLoadingSeconds: 0)
        let raw = r.segments.map {
            SpeakerTurn(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId)
        }
        let database = r.speakerDatabase ?? [:]
        // The corrections are a refinement: if embedding fails, the diarizer's own answer stands.
        do {
            let long = raw.indices.filter { raw[$0].end - raw[$0].start >= Self.embeddableTurn }
            let embs = long.isEmpty ? [] : try await d.embedSpans(
                audioSource: source, spans: long.map { raw[$0].start..<raw[$0].end })
            var byTurn: [Int: [Float]] = [:]
            for (i, e) in zip(long, embs) { byTurn[i] = e }
            let voiced = raw.indices.map {
                VoicedTurn(start: raw[$0].start, end: raw[$0].end, speaker: raw[$0].speaker, embedding: byTurn[$0])
            }
            var (turns, voices) = VoiceSplit.split(voiced, voices: database)
            let stretches = FinalTranscript.uncoveredStretches(words, turns: turns)
            if !stretches.isEmpty, !voices.isEmpty {
                let es = try await d.embedSpans(audioSource: source, spans: stretches)
                for (s, e) in zip(stretches, es) {
                    if let id = VoiceSplit.nearest(e, in: voices) {
                        turns.append(SpeakerTurn(start: s.lowerBound, end: s.upperBound, speaker: id))
                    }
                }
                turns.sort { $0.start < $1.start }
            }
            return (turns, voices)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return (raw, database)
        }
    }

    private func words(_ url: URL?) async throws -> [TimedWord] {
        guard let url, FileManager.default.fileExists(atPath: url.path), let asr else { return [] }
        var state = TdtDecoderState.make()
        let result: ASRResult
        do {
            result = try await asr.transcribe(url, decoderState: &state)
        } catch ASRError.invalidAudioData {
            return []   // too short to hold speech
        }
        let tokens = (result.tokenTimings ?? []).map { (token: $0.token, start: $0.startTime, end: $0.endTime) }
        return FinalTranscript.words(fromTokens: tokens)
    }
}
