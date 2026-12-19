import Foundation

/// Decides when a meeting starts and ends from the meeting app's audio activity,
/// observed about once a second.
///
/// A meeting starts when the app's microphone input has run for `startAfter` seconds in a
/// row; sound output alone (ringing, notification sounds, a video) never starts one. It stays
/// on while input or output runs, so a mute that closes the mic doesn't end it, and ends when
/// neither has run for `endAfter` seconds, so a device switch doesn't split it.
public struct MeetingDetector: Sendable {
    public enum Event: Equatable, Sendable { case started, ended }

    public let startAfter: TimeInterval
    public let endAfter: TimeInterval
    public private(set) var inMeeting = false
    private var inputSince: TimeInterval?
    private var quietSince: TimeInterval?

    public init(startAfter: TimeInterval = 3, endAfter: TimeInterval = 20) {
        self.startAfter = startAfter
        self.endAfter = endAfter
    }

    /// One observation at time `t` (seconds); returns an event when the meeting starts or ends.
    public mutating func observe(input: Bool, output: Bool, at t: TimeInterval) -> Event? {
        inputSince = input ? (inputSince ?? t) : nil
        if !inMeeting {
            guard let since = inputSince, t - since >= startAfter else { return nil }
            inMeeting = true
            quietSince = nil
            return .started
        }
        if input || output {
            quietSince = nil
            return nil
        }
        quietSince = quietSince ?? t
        guard let q = quietSince, t - q >= endAfter else { return nil }
        inMeeting = false
        quietSince = nil
        inputSince = nil
        return .ended
    }
}

/// What the meeting apps are doing with audio right now.
public struct MeetingActivity: Equatable, Sendable {
    public var input: Bool
    public var output: Bool
    /// The configured bundle ID of the app that is active, if any.
    public var app: String?

    public init(input: Bool, output: Bool, app: String?) {
        self.input = input
        self.output = output
        self.app = app
    }

    public static let none = MeetingActivity(input: false, output: false, app: nil)
}
