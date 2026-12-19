/// Decides which audio device to capture on, following the meeting app.
///
/// The meeting app reports its device only while it plays or records. Until then we use the
/// fallback (system default); once it reports one, we move there; when it goes quiet we stay,
/// unless the device we are on has gone away (headset unplugged, AirPods back in the case).
public enum DeviceFollower {
    /// The device to move to, or nil to stay on `current`.
    public static func nextDevice(current: String?, observed: String?, fallback: String?,
                                  isAvailable: (String) -> Bool = { _ in true }) -> String? {
        let observed = observed.flatMap { isAvailable($0) ? $0 : nil }
        let current = current.flatMap { isAvailable($0) ? $0 : nil }
        let target = observed ?? current ?? fallback
        return target == current ? nil : target
    }
}

/// Notices a capture that has gone quiet: no callback from Core Audio for `limit` seconds.
public struct CaptureHealth: Sendable {
    public enum Verdict: Equatable, Sendable { case ok, stalled }
    public static let limit: Double = 4

    private var lastCount = -1
    private var lastChange: Double = 0

    public init() {}

    /// `callbacks` is how many callbacks the capture has had so far; `now` is seconds.
    public mutating func check(callbacks: Int, now: Double) -> Verdict {
        if callbacks != lastCount || lastCount < 0 {
            lastCount = callbacks
            lastChange = now
            return .ok
        }
        if now - lastChange > Self.limit {
            lastChange = now   // give the reopen time before the next verdict
            return .stalled
        }
        return .ok
    }

    /// Forget the history, after reopening.
    public mutating func reset(now: Double) { lastCount = -1; lastChange = now }
}
