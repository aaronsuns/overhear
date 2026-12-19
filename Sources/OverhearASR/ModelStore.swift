import FluidAudio
import Foundation

public enum ModelStore {
    /// `~/Library/Application Support/overhear/models`
    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/overhear/models", isDirectory: true)
    }

    /// Parakeet TDT 0.6B v3 (multilingual). Downloaded on first use, then loaded from disk.
    public static func loadParakeetV3(progress: @escaping @Sendable (Double) -> Void) async throws -> AsrModels {
        let dir = folder.appendingPathComponent(AsrModels.defaultCacheDirectory(for: .v3).lastPathComponent)
        return try await AsrModels.downloadAndLoad(to: dir, version: .v3) { p in progress(p.fractionCompleted) }
    }
}

/// The streaming Nemotron model on disk. Each track loads its own copy into its own manager.
public struct NemotronModel: Sendable {
    public let baseFolder: URL
    static let config = UnifiedConfig(family: .nemotronMultilingual(.auto))
    static let precision = UnifiedEncoderPrecision.fp16   // int8 lost accuracy in FluidAudio's checks

    func makeManager() async throws -> StreamingUnifiedAsrManager {
        let m = StreamingUnifiedAsrManager(config: Self.config, encoderPrecision: Self.precision)
        try await m.loadModels(to: baseFolder)
        return m
    }
}

extension ModelStore {
    /// Nemotron Unified ASR 0.6B, streaming, 25 European languages, about 2 s latency.
    /// Downloads on first use.
    public static func loadNemotronStreaming(progress: @escaping @Sendable (Double) -> Void) async throws -> NemotronModel {
        let m = StreamingUnifiedAsrManager(config: NemotronModel.config, encoderPrecision: NemotronModel.precision)
        try await m.loadModels(to: folder) { p in progress(p.fractionCompleted) }
        await m.cleanup()
        return NemotronModel(baseFolder: folder)
    }
}

extension ModelStore {
    /// The offline speaker diarizer's models (pyannote community-1, CC-BY-4.0).
    public static var diarizerFolder: URL { folder.appendingPathComponent("speaker-diarization", isDirectory: true) }
}
