import AppKit
import FluidAudio
import Foundation
import OverhearASR
import OverhearAudio
import OverhearCore

/// App-wide state: settings, the loaded speech model and the meeting controller.
@MainActor
public final class AppModel: ObservableObject {
    public static let version = "0.1.0"

    @Published public var settings: Settings {
        didSet {
            try? SettingsStore.save(settings)
            controller.settings = settings
        }
    }
    @Published public private(set) var modelProgress: Double?
    public let controller: MeetingController
    private let loader: ModelLoader

    public init() {
        let s = SettingsStore.load()
        settings = s
        let loader = ModelLoader()
        self.loader = loader
        controller = MeetingController(
            settings: s,
            makeSources: {
                let current = SettingsStore.load()
                let bundle = AudioProcesses.runningMeetingApp(bundleIDs: current.meetingAppBundleIDs)
                return (me: MicSource(deviceUID: current.micDeviceUID, followBundleIDs: current.meetingAppBundleIDs),
                        others: ProcessTapSource(bundleIDs: current.meetingAppBundleIDs),
                        app: bundle.map(Self.appName) ?? "system audio")
            },
            makeTranscriber: { _ in NemotronTranscriber(engine: try await loader.load()) },
            version: Self.version)
        loader.onProgress = { [weak self] p in self?.modelProgress = p }
        // Old audio is cleared at launch as well as after each meeting.
        let folder = s.audioFolder, days = s.keepAudioDays
        Task.detached(priority: .background) { AudioRetention.sweep(folder: folder, keepDays: days) }
    }

    public var isFirstRun: Bool {
        !FileManager.default.fileExists(atPath: SettingsStore.defaultURL.path)
    }

    public func openOutputFolder() {
        try? FileManager.default.createDirectory(at: settings.outputFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.outputFolder)
    }

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// Loads the speech model once and shares it between tracks.
@MainActor
final class ModelLoader {
    var onProgress: (@MainActor @Sendable (Double?) -> Void)?
    private var task: Task<NemotronModel, Error>?

    func load() async throws -> NemotronModel {
        if let t = task { return try await t.value }
        let report = onProgress
        let t = Task { @MainActor in
            report?(0)
            defer { report?(nil) }
            return try await ModelStore.loadNemotronStreaming { p in
                Task { @MainActor in report?(p) }
            }
        }
        task = t
        do {
            return try await t.value
        } catch {
            task = nil
            throw error
        }
    }
}
