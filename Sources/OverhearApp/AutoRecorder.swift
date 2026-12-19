import Foundation
import OverhearCore

/// Starts and stops recording with meetings in the meeting apps.
///
/// Polls the apps' audio activity once a second and feeds it to a `MeetingDetector`. A
/// recording is started only when a meeting starts, so stopping one by hand (or skipping it)
/// lasts until that meeting ends. Only recordings it started are stopped when the meeting ends.
@MainActor
public final class AutoRecorder: ObservableObject {
    /// The meeting app of the meeting in progress; nil when there is none.
    @Published public private(set) var meetingApp: String?
    /// Called after a recording was started automatically, with its title, app and file.
    public var onAutoStart: (@MainActor (_ title: String, _ app: String?, _ file: URL) -> Void)?

    /// Seconds to wait before trying again after an automatic start failed.
    static let retryAfter: TimeInterval = 30

    private let controller: MeetingController
    private let settings: () -> Settings
    private let activity: () -> MeetingActivity
    private let title: () async -> String?
    private let now: @Sendable () -> Date
    private let origin: Date
    private var detector = MeetingDetector()
    private var timer: Task<Void, Never>?
    /// The meeting in progress should be recorded: set when it starts, cleared when it ends or
    /// when the user stops or skips its recording. While set, a recording is (re)started whenever
    /// the controller is free, so a busy controller, a failed start or a limit stop can't lose it.
    private var wanted = false
    private var retryAt: Date?
    private var seenStops = 0

    public init(controller: MeetingController, settings: @escaping () -> Settings,
                activity: @escaping () -> MeetingActivity, title: @escaping () async -> String?,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.controller = controller
        self.settings = settings
        self.activity = activity
        self.title = title
        self.now = now
        origin = now()
    }

    /// Polls once a second until the app quits.
    public func start() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// One step: observe the meeting apps and start or stop recording.
    public func poll() async {
        guard settings().autoRecord else {
            // Off: don't read Core Audio, and start afresh when it is turned on again.
            detector = MeetingDetector()
            wanted = false
            meetingApp = nil
            return
        }
        let a = activity()
        switch detector.observe(input: a.input, output: a.output, at: now().timeIntervalSince(origin)) {
        case .started:
            meetingApp = a.app
            wanted = true
            retryAt = nil
            seenStops = controller.lastStop?.count ?? 0
        case .ended:
            meetingApp = nil
            wanted = false
            if controller.startedBy == .auto { await controller.stop() }
        case nil:
            break
        }
        // The user stopped this meeting's recording: leave the rest of the meeting alone.
        if let last = controller.lastStop, last.count != seenStops {
            seenStops = last.count
            if last.origin == .auto, last.reason == .user { wanted = false }
        }
        guard wanted, controller.state == .idle, retryAt.map({ now() >= $0 }) ?? true else { return }
        let t = await title()
        await controller.start(title: t, origin: .auto)
        if case let .recording(_, url) = controller.state {
            retryAt = nil
            onAutoStart?(t ?? "meeting", meetingApp, url)
        } else {
            retryAt = now() + Self.retryAfter
        }
    }

    /// "Don't record this one" for the meeting in progress.
    public func skipCurrentMeeting() async {
        guard controller.startedBy == .auto, let url = controller.currentURL else { return }
        await skip(recording: url)
    }

    /// "Don't record this one" for the recording whose transcript is `url` (from its
    /// notification): deletes it even if it has finished, and touches no other recording.
    public func skip(recording url: URL) async {
        if controller.currentURL == url { wanted = false }
        await controller.discard(recording: url)
    }
}
