/// Keeps a track's audio on the wall clock.
///
/// A track's time is the number of samples written to it, so any gap in capture (a device
/// reopening, an outage, sleep) would pull everything after it earlier. Before each buffer,
/// this says how much silence to insert so the track catches up with the time since recording
/// began. Small timing jitter is ignored.
public struct GapFiller: Sendable {
    /// A shortfall below this many seconds is jitter, not a gap.
    public static let tolerance: Double = 0.5

    public let rate: Double
    private var written = 0

    public init(rate: Double) { self.rate = rate }

    /// Frames of silence to insert before a buffer of `frames` that arrived `at` seconds after
    /// recording began (the buffer is taken to end at `at`).
    public mutating func silenceBefore(frames: Int, at seconds: Double) -> Int {
        let expectedStart = Int((seconds * rate).rounded()) - frames
        let shortfall = expectedStart - written
        let pad = Double(shortfall) / rate > Self.tolerance ? shortfall : 0
        written += pad + frames
        return pad
    }
}
