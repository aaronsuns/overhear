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
        if let others, !otherWords.isEmpty { d = try await diarize(others) }
        let r = FinalTranscript.build(me: meWords, others: otherWords, turns: d.turns, myName: myName,
                                      known: library.match(d.voices))
        return FinalResult(lines: r.lines, speakers: r.speakers, voices: r.voiceIDs.compactMapValues { d.voices[$0] })
    }

    /// Who spoke when on one track, with the diarizer's own speaker ids, and each voice's
    /// embedding (256 numbers, not normalised) under the same id.
    public func diarize(_ url: URL) async throws -> (turns: [SpeakerTurn], voices: [String: [Float]]) {
        // Not Sendable, so it lives only for this call (which also frees it between meetings).
        let d = OfflineDiarizerManager(config: diarizerConfig)
        try await d.prepareModels(directory: ModelStore.diarizerFolder)
        let r = try await d.process(url)
        let turns = r.segments.map {
            SpeakerTurn(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId)
        }
        return (turns, r.speakerDatabase ?? [:])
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
