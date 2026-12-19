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
    /// Called after a recording was started automatically, with its title and app.
    public var onAutoStart: (@MainActor (_ title: String, _ app: String?) -> Void)?

    private let controller: MeetingController
    private let settings: () -> Settings
    private let activity: () -> MeetingActivity
    private let title: () async -> String?
    private let now: @Sendable () -> Date
    private let origin: Date
    private var detector = MeetingDetector()
    private var timer: Task<Void, Never>?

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
                await self?.poll()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// One step: observe the meeting apps and start or stop recording.
    public func poll() async {
        let a = activity()
        switch detector.observe(input: a.input, output: a.output, at: now().timeIntervalSince(origin)) {
        case .started:
            meetingApp = a.app
            guard settings().autoRecord, controller.state == .idle else { return }
            let t = await title()
            await controller.start(title: t, origin: .auto)
            if case .recording = controller.state { onAutoStart?(t ?? "meeting", a.app) }
        case .ended:
            meetingApp = nil
            if controller.startedBy == .auto { await controller.stop() }
        case nil:
            break
        }
    }

    /// "Don't record this one": drops the automatic recording of the meeting in progress.
    /// Nothing more is recorded until that meeting ends.
    public func skipCurrentMeeting() async {
        guard controller.startedBy == .auto else { return }
        await controller.discard()
    }
}
