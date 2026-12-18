import Foundation

/// Measures the real sample rate of a capture stream from callback timestamps.
///
/// Devices do not always deliver at the rate they report: AirPods in a call deliver 24 kHz
/// while the tap or device says 48 kHz. Frames counted over the last half second of host
/// time, snapped to a standard rate, are what the audio really is.
final class RateEstimator: @unchecked Sendable {
    static let standard: [Double] = [8_000, 11_025, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000]
    static let window = 0.5      // seconds of callbacks used
    static let minSpan = 0.3     // seconds needed before trusting a measurement
    static let maxGap = 0.2      // a longer pause between callbacks restarts the measurement

    private(set) var rate: Double
    private var points: [(t: Double, frames: Int)] = []

    init(label: Double) { rate = label }

    /// Adds one callback (its frame count and host time in seconds); returns the current rate.
    func add(frames: Int, hostSeconds t: Double) -> Double {
        if let last = points.last, t - last.t > Self.maxGap || t < last.t { points.removeAll() }
        points.append((t, frames))
        while let first = points.first, t - first.t > Self.window, points.count > 2 { points.removeFirst() }
        guard let first = points.first, t - first.t >= Self.minSpan else { return rate }
        // Frames delivered after the first callback, over the time since it.
        let delivered = points.dropFirst().reduce(0) { $0 + $1.frames }
        let measured = Double(delivered) / (t - first.t)
        if let snap = Self.standard.min(by: { abs($0 - measured) < abs($1 - measured) }),
           abs(snap - measured) / snap < 0.06 {
            rate = snap
        }
        return rate
    }
}
