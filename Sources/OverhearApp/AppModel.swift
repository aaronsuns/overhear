import AppKit
import FluidAudio
import Foundation
import OverhearASR
import OverhearAudio
import OverhearCore

/// App-wide state: settings, the loaded speech model and the meeting controller.
@MainActor
public final class AppModel: ObservableObject {
    /// The app's version from its Info.plist (the release tag); "dev" when run outside the app bundle.
    public static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    @Published public var settings: Settings {
        didSet {
            try? SettingsStore.save(settings)
            controller.settings = settings
        }
    }
    @Published public private(set) var modelProgress: Double?
    /// The voices the user has named.
    @Published public private(set) var voiceLibrary = VoiceLibrary.load()
    /// macOS refused the microphone; the menu says so. Checked again each time the menu opens.
    @Published public var microphoneDenied = false
    public let controller: MeetingController
    public let autoRecorder: AutoRecorder
    public let finalPass: FinalPassQueue
    private let loader: ModelLoader
    private let notifier = Notifier()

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
            makeSpeakerTracker: { myName in
                let t = LiveSpeakerTracker(library: VoiceLibrary.load(), myName: myName)
                try await t.load()
                return t
            },
            version: Self.version)
        let c = controller
        let pass = FinalPass()
        finalPass = FinalPassQueue(
            settings: { c.settings },
            isRecording: { c.isBusy },
            process: { me, others, name in
                // Background priority: it must never slow down a meeting being recorded.
                let work = Task.detached(priority: .background) {
                    // The models are freed after each meeting: they are not needed until the next.
                    do {
                        let r = try await pass.run(me: me, others: others, myName: name, library: VoiceLibrary.load())
                        await pass.unload()
                        return r
                    } catch {
                        await pass.unload()
                        throw error
                    }
                }
                return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            },
            event: { start in c.settings.useCalendarTitles ? CalendarTitle.meetingEvent(at: start) : nil },
            libraryNames: { VoiceLibrary.load().voices.map(\.name) })
        let queue = finalPass
        controller.onFinished = { url in queue.enqueue(url) }
        queue.resumeUnfinished(in: s.outputFolder)
        autoRecorder = AutoRecorder(
            controller: c,
            settings: { c.settings },
            activity: { AudioProcesses.activity(bundleIDs: c.settings.meetingAppBundleIDs) },
            title: { c.settings.useCalendarTitles ? CalendarTitle.current() : nil })
        let notifier = notifier
        autoRecorder.onAutoStart = { title, app, file in
            notifier.recordingStarted(title: title, app: app.map(Self.appName) ?? "meeting app", file: file)
        }
        loader.onProgress = { [weak self] p in self?.modelProgress = p }
        let auto = autoRecorder
        notifier.onSkip = { file in await auto.skip(recording: file) }
        autoRecorder.start()
        // Permissions are asked for now, not when the first meeting starts. The calendar setting
        // can be on without macOS having asked (set in the file, or access reset). The first run
        // asks from its welcome window instead.
        if !isFirstRun {
            let notify = s.autoRecord, calendar = s.useCalendarTitles
            Task { [weak self] in
                if await !Permissions.askAtLaunch(notifications: notify, calendar: calendar) {
                    self?.settings.useCalendarTitles = false
                }
                self?.microphoneDenied = Permissions.microphoneDenied
            }
        }
        // Old audio is cleared at launch as well as after each meeting.
        let folder = s.audioFolder, days = s.keepAudioDays, output = s.outputFolder
        Task.detached(priority: .background) {
            AudioRetention.sweep(folder: folder, keepDays: days)
            SpeakerNaming.sweep(outputFolder: output)
        }
    }

    /// Names the speakers of `transcript` (label → name) and remembers their voices.
    public func nameSpeakers(in transcript: URL, names: [String: String]) throws {
        var library = VoiceLibrary.load()
        try SpeakerNaming.apply(transcript: transcript, names: names, myName: settings.myName, library: &library)
        try library.save()
        voiceLibrary = library
    }

    public func forgetVoice(_ name: String) throws {
        var library = VoiceLibrary.load()
        library.forget(name)
        try library.save()
        voiceLibrary = library
    }

    public var isFirstRun: Bool {
        !FileManager.default.fileExists(atPath: SettingsStore.defaultURL.path)
    }

    public func openOutputFolder() {
        try? FileManager.default.createDirectory(at: settings.outputFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.outputFolder)
    }

    /// The configured meeting apps by name, for the menu ("Microsoft Teams or zoom.us").
    public var meetingAppNames: String {
        let names = settings.meetingAppBundleIDs
            .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
            .map(Self.appName)
        return names.isEmpty ? "your meeting apps" : ListFormatter.localizedString(byJoining: Array(Set(names)).sorted())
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
