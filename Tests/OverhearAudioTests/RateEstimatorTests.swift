import Testing
@testable import OverhearAudio

/// Feeds `seconds` of callbacks of `frames` each at the true `rate`; returns the estimate.
private func run(_ e: RateEstimator, rate: Double, frames: Int = 512, seconds: Double, from t0: Double = 100) -> Double? {
    var t = t0
    var last: Double?
    while t < t0 + seconds {
        last = e.add(frames: frames, hostSeconds: t)
        t += Double(frames) / rate
    }
    return last
}

@Test func labelUntilMeasured() {
    let e = RateEstimator(label: 48_000)
    #expect(e.add(frames: 512, hostSeconds: 1) == 48_000)
}

@Test func measures24kUnder48kLabel() {
    #expect(run(RateEstimator(label: 48_000), rate: 24_000, seconds: 1) == 24_000)
}

@Test func keepsCorrectLabel() {
    #expect(run(RateEstimator(label: 48_000), rate: 48_000, seconds: 1) == 48_000)
}

@Test func snapsJitterToStandardRate() {
    // 24 480 frames/s measured (clock jitter) is still 24 kHz.
    #expect(run(RateEstimator(label: 16_000), rate: 24_480, seconds: 1) == 24_000)
}

@Test func followsRateChangeMidStream() {
    let e = RateEstimator(label: 48_000)
    _ = run(e, rate: 48_000, seconds: 2, from: 0)
    #expect(run(e, rate: 24_000, seconds: 2, from: 2) == 24_000)
}

@Test func gapResetsMeasurement() {
    // A pause in callbacks (device switch) must not read as a low rate.
    let e = RateEstimator(label: 48_000)
    _ = run(e, rate: 48_000, seconds: 1, from: 0)
    #expect(run(e, rate: 48_000, seconds: 1, from: 5) == 48_000)
}
