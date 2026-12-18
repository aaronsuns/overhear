import AVFoundation
import Foundation
import Testing
@testable import OverhearAudio

private func sine(rate: Double, channels: AVAudioChannelCount, seconds: Double, amp: Float = 0.5) -> AVAudioPCMBuffer {
    let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let n = AVAudioFrameCount(rate * seconds)
    let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
    b.frameLength = n
    for c in 0..<Int(channels) {
        for i in 0..<Int(n) { b.floatChannelData![c][i] = amp * sin(Float(i) * 2 * .pi * 440 / Float(rate)) }
    }
    return b
}

private func rms(_ b: AVAudioPCMBuffer) -> Float {
    let p = b.floatChannelData![0]
    var s: Float = 0
    for i in 0..<Int(b.frameLength) { s += p[i] * p[i] }
    return (s / Float(b.frameLength)).squareRoot()
}

@Test func resamples48kStereoTo16kMono() {
    let r = Resampler()
    let out = r.to16kMono(sine(rate: 48_000, channels: 2, seconds: 1))
    let total = Int(out.frameLength) + Int(r.flush().frameLength)
    #expect(abs(total - 16_000) <= 160)
    #expect(out.format.channelCount == 1)
    #expect(out.format.sampleRate == 16_000)
}

@Test func resamplePreservesLoudness() {
    let input = sine(rate: 48_000, channels: 2, seconds: 1)
    let out = Resampler().to16kMono(input)
    #expect(abs(rms(out) - rms(input)) / rms(input) < 0.1)
}

@Test func resamplerKeepsStateAcrossBuffers() {
    let r = Resampler()
    var total = 0
    for _ in 0..<10 { total += Int(r.to16kMono(sine(rate: 48_000, channels: 1, seconds: 0.1)).frameLength) }
    total += Int(r.flush().frameLength)
    #expect(abs(total - 16_000) <= 160)
}

@Test func trackFileReadableWithoutClose() throws {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-\(UUID().uuidString).caf")
    let f = try TrackFile(url: u)
    // Spec: a crash loses at most a few seconds. Write 6 s, read without closing.
    for _ in 0..<12 { try f.write(sine(rate: 16_000, channels: 1, seconds: 0.5)) }
    let read = try AVAudioFile(forReading: u)
    #expect(Double(read.length) / read.processingFormat.sampleRate >= 5.9)
    f.close()
}

/// Waits for a stream to end, or gives up after `seconds`. True if it ended.
private func ends(_ stream: AsyncStream<Void>, within seconds: Double) async -> Bool {
    await withTaskGroup(of: Bool.self) { g in
        g.addTask { for await _ in stream {}; return true }
        g.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); return false }
        let first = await g.next()!
        g.cancelAll()
        return first
    }
}

@Test func processTapStopEndsRestarts() async {
    let s = ProcessTapSource(bundleIDs: [])
    s.stop()
    #expect(await ends(s.restarts, within: 1))
}

@Test func micStopEndsRestarts() async {
    let s = MicSource(deviceUID: nil)
    s.stop()
    #expect(await ends(s.restarts, within: 1))
}
