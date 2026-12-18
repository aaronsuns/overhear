/// Decides which audio device to capture on, following the meeting app.
///
/// The meeting app reports its device only while it plays or records. Until then we use the
/// fallback (system default); once it reports one, we move there; when it goes quiet we stay.
public enum DeviceFollower {
    /// The device to move to, or nil to stay on `current`.
    public static func nextDevice(current: String?, observed: String?, fallback: String?) -> String? {
        let target = observed ?? current ?? fallback
        return target == current ? nil : target
    }
}
