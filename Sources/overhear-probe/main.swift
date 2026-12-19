import AVFoundation
import Foundation
import OverhearASR
import OverhearAudio

// Manual check of audio capture: records the meeting app (or all system audio) and the
// microphone to two CAF files and prints each track's peak level per second.
// Usage: overhear-probe record <seconds> [bundle-id ...]

let args = CommandLine.arguments
// overhear-probe activity <seconds> [bundle-ids]: the meeting apps' mic/sound state each second.
if args.count >= 3, args[1] == "activity", let seconds = Int(args[2]) {
    let ids = args.count > 3 ? Array(args[3...]) : Settings.default.meetingAppBundleIDs
    var detector = MeetingDetector()
    for t in 0..<seconds {
        let a = AudioProcesses.activity(bundleIDs: ids)
        let event = detector.observe(input: a.input, output: a.output, at: Double(t)).map { " -> \($0)" } ?? ""
        print("\(Date().formatted(date: .omitted, time: .standard)) mic=\(a.input ? 1 : 0) sound=\(a.output ? 1 : 0) \(a.app ?? "-")\(event)")
        fflush(stdout)
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }
    exit(0)
}

// overhear-probe compress <in.caf> <out.m4a>: the same compression the app does after a meeting.
if args.count == 4, args[1] == "compress" {
    try AudioCompressor.compress(URL(fileURLWithPath: args[2]), to: URL(fileURLWithPath: args[3]))
    exit(0)
}

// overhear-probe transcribe <file>: runs the live model over a recorded file.
if args.count == 3, args[1] == "transcribe" {
    let f = try AVAudioFile(forReading: URL(fileURLWithPath: args[2]))
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: b)
    let t = NemotronTranscriber(engine: try await ModelStore.loadNemotronStreaming { _ in })
    try await t.start(track: .others)
    let printer = Task { for await s in t.segments where s.isFinal { print(TranscriptLine(start: s.start, speaker: "-", text: s.text).rendered()) } }
    await t.feed(Resampler().to16kMono(b))
    try await t.finish()
    await printer.value
    exit(0)
}
guard args.count >= 3, args[1] == "record", let seconds = Double(args[2]) else {
    print("usage: overhear-probe record <seconds> [bundle-id ...]")
    exit(2)
}
let flags = Set(args.filter { $0.hasPrefix("--") })
let rest = args.dropFirst(3).filter { !$0.hasPrefix("--") }
let ids = rest.isEmpty ? ["com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos"] : Array(rest)

final class Track: @unchecked Sendable {
    let name: String
    let file: TrackFile
    let resampler = Resampler()
    var peak: Float = 0
    var rawFrames = 0
    init(_ name: String) throws {
        self.name = name
        file = try TrackFile(url: URL(fileURLWithPath: "probe-\(name).caf"))
    }
    func take(_ b: AVAudioPCMBuffer) {
        rawFrames += Int(b.frameLength)
        let m = resampler.to16kMono(b)
        try? file.write(m)
        if let p = m.floatChannelData?[0] {
            for i in 0..<Int(m.frameLength) { peak = max(peak, abs(p[i])) }
        }
    }
}

let others = ProcessTapSource(bundleIDs: ids)
let mic = MicSource(deviceUID: nil, followBundleIDs: ids)
let tOthers = try Track("others")
let tMe = try Track("me")
do {
    if !flags.contains("--no-tap") { try others.start() }
    if !flags.contains("--no-mic") { try mic.start() }
} catch {
    print("capture failed: \(error)")
    exit(1)
}
print(others.isSystemWide ? "tapping all system audio" : "tapping meeting app")
for d in AudioProcesses.describe(bundleIDs: ids) { print("  process: \(d)") }
print("  tap device: \(others.outputDeviceUID ?? "none")")
Task { for await b in others.buffers { tOthers.take(b) } }
Task { for await b in mic.buffers { tMe.take(b) } }

func db(_ v: Float) -> String { v <= 0 ? "-inf" : String(format: "%.0f", 20 * log10(v)) }
for s in 1...Int(seconds) {
    try await Task.sleep(nanoseconds: 1_000_000_000)
    print("\(s)s  others \(db(tOthers.peak)) dBFS \(tOthers.rawFrames) fr/s   me \(db(tMe.peak)) dBFS \(tMe.rawFrames) fr/s   [\(others.rates ?? "-") | mic \(mic.currentUID ?? "default") \(mic.lastFormat ?? "-") \(mic.lastError ?? "")]")
    tOthers.rawFrames = 0
    tMe.rawFrames = 0
    tOthers.peak = 0
    tMe.peak = 0
}
others.stop()
mic.stop()
try? tOthers.file.write(tOthers.resampler.flush())
tOthers.file.close()
tMe.file.close()
print("wrote probe-others.caf and probe-me.caf")
