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
