import AVFoundation
import Foundation
import OverhearASR
import OverhearAudio
import OverhearCore
import FluidAudio

// Manual check of audio capture: records the meeting app (or all system audio) and the
// microphone to two CAF files and prints each track's peak level per second.
// Usage: overhear-probe record <seconds> [bundle-id ...]

let args = CommandLine.arguments
// overhear-probe quality [--scripts dir] [--limits file] [--report file.json]: the speaking
// quality test (scripted meetings through the real models, scored against the script).
if args.count >= 2, args[1] == "quality" {
    exit(try await Quality.run(args))
}
// overhear-probe name <transcript.md> "Speaker 1=Anna" ... [--me <my name>]: names a meeting's
// voices as the Name speakers window does (renames the lines, teaches the voice library).
if args.count >= 4, args[1] == "name" {
    let me = args.firstIndex(of: "--me").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? ""
    var names: [String: String] = [:]
    for a in args.dropFirst(3) where a.contains("=") {
        let p = a.split(separator: "=", maxSplits: 1).map(String.init)
        names[p[0]] = p[1]
    }
    var library = VoiceLibrary.load()
    try SpeakerNaming.apply(transcript: URL(fileURLWithPath: args[2]), names: names, myName: me, library: &library)
    try library.save()
    print("named \(names.count) voices; library: \(library.voices.map(\.name).sorted())")
    exit(0)
}
// overhear-probe turn-voices <file> <out.json>: the diarizer's turns with a voice embedding per
// turn (turns of 1 s or more) and each voice's own embedding, as JSON for analysis.
if args.count == 4, args[1] == "turn-voices" {
    let d = OfflineDiarizerManager(config: .default)
    try await d.prepareModels(directory: ModelStore.diarizerFolder)
    let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: args[2]))
    let r = try await d.process(audio: samples)
    let long = r.segments.filter { $0.endTimeSeconds - $0.startTimeSeconds >= 1.0 }
    let embs = try await d.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples),
                                      spans: long.map { Double($0.startTimeSeconds)..<Double($0.endTimeSeconds) })
    let turns: [[String: Any]] = zip(long, embs).map { s, e in
        ["start": s.startTimeSeconds, "end": s.endTimeSeconds, "speaker": s.speakerId, "emb": e]
    }
    let all: [[String: Any]] = r.segments.map { ["start": $0.startTimeSeconds, "end": $0.endTimeSeconds, "speaker": $0.speakerId] }
    let out: [String: Any] = ["turns": turns, "segments": all, "voices": r.speakerDatabase ?? [:]]
    try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: args[3]))
    print("\(r.segments.count) turns, \(long.count) embedded, \(r.speakerDatabase?.count ?? 0) voices")
    exit(0)
}
// overhear-probe diarize <file> [--threshold x] [--min n] [--num n]: who spoke when, voices only
// (no speech model), with each voice's total speaking time. For tuning the voice separation.
if args.count >= 3, args[1] == "diarize" {
    func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    var c = OfflineDiarizerConfig.default
    if let t = opt("--threshold").flatMap(Double.init) { c.clustering.threshold = t }
    if let n = opt("--min").flatMap(Int.init) { c.clustering.minSpeakers = n }
    if let n = opt("--num").flatMap(Int.init) { c.clustering.numSpeakers = n }
    if let x = opt("--minseg").flatMap(Double.init) { c.embedding.minSegmentDurationSeconds = x }
    if args.contains("--overlap") { c.embedding.excludeOverlap = false }
    if args.contains("--refined") {
        let t0 = Date()
        let r = try await FinalPass().diarize(URL(fileURLWithPath: args[2]))
        var total: [String: Double] = [:]
        for t in r.turns { total[t.speaker, default: 0] += t.end - t.start }
        print("refined: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, \(total.count) voices")
        for (k, v) in total.sorted(by: { $0.value > $1.value }) { print(String(format: "  %@ %6.0f s", k, v)) }
        for t in r.turns { print(String(format: "  %7.1f–%7.1f  %@", t.start, t.end, t.speaker)) }
        exit(0)
    }
    let d = OfflineDiarizerManager(config: c)
    try await d.prepareModels(directory: ModelStore.diarizerFolder)
    let t0 = Date()
    let r = args.contains("--samples")
        ? try await d.process(audio: try AudioConverter().resampleAudioFile(URL(fileURLWithPath: args[2])))
        : try await d.process(URL(fileURLWithPath: args[2]))
    var total: [String: Float] = [:]
    for s in r.segments { total[s.speakerId, default: 0] += s.endTimeSeconds - s.startTimeSeconds }
    print("diarize: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, \(total.count) voices, \(String(format: "%.0f", total.values.reduce(0, +))) s of turns")
    for (k, v) in total.sorted(by: { $0.value > $1.value }) { print(String(format: "  %@ %6.0f s", k, v)) }
    for s in r.segments { print(String(format: "  %7.1f–%7.1f  %@", s.startTimeSeconds, s.endTimeSeconds, s.speakerId)) }
    exit(0)
}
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
// overhear-probe final <me-file|-> <others-file|-> [--name N] [--threshold T] [--turns] [--library voices.json]:
// the after-the-meeting pass on saved recordings, with how long each stage took.
if args.count >= 4, args[1] == "final" {
    func file(_ a: String) -> URL? { a == "-" ? nil : URL(fileURLWithPath: a) }
    func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let pass = FinalPass(clusteringThreshold: opt("--threshold").flatMap(Double.init))
    var t0 = Date()
    try await pass.load()
    print("load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
    if args.contains("--turns"), let o = file(args[3]) {
        t0 = Date()
        let turns = try await pass.diarize(o).turns
        print("diarize: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, \(Set(turns.map(\.speaker)).count) voices")
        for t in turns { print(String(format: "  %7.1f–%7.1f  %@", t.start, t.end, t.speaker)) }
    }
    t0 = Date()
    let library = opt("--library").map { VoiceLibrary.load(from: URL(fileURLWithPath: $0)) } ?? VoiceLibrary()
    let r = try await pass.run(me: file(args[2]), others: file(args[3]), myName: opt("--name") ?? "Me", library: library)
    print("final pass: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, speakers: \(r.speakers)")
    for l in r.lines { print(l.rendered()) }
    exit(0)
}
// overhear-probe voices <file> <file>...: each file's voices and how far apart every two are
// (cosine distance: 0 = same direction, 1 = unrelated).
if args.count >= 3, args[1] == "voices" {
    let pass = FinalPass()
    var all: [(String, [Float])] = []
    for a in args.dropFirst(2) {
        let r = try await pass.diarize(URL(fileURLWithPath: a))
        let name = URL(fileURLWithPath: a).deletingPathExtension().lastPathComponent
        for id in r.voices.keys.sorted() {
            let secs = r.turns.filter { $0.speaker == id }.reduce(0) { $0 + $1.end - $1.start }
            print(String(format: "%@/%@: %.1f s", name, id, secs))
            all.append(("\(name)/\(id)", r.voices[id]!))
        }
    }
    func dist(_ a: [Float], _ b: [Float]) -> Float {
        var d: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices { d += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return 1 - d / (na.squareRoot() * nb.squareRoot())
    }
    for i in all.indices { for j in all.indices where j > i {
        print(String(format: "%.3f  %@  %@", dist(all[i].1, all[j].1), all[i].0, all[j].0))
    } }
    exit(0)
}
// overhear-probe live-speakers <file> [--library voices.json] [--name N]: streams a file through
// the live speaker tracker in 0.1 s pieces, as live audio arrives, and prints its events.
if args.count >= 3, args[1] == "live-speakers" {
    func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let library = opt("--library").map { VoiceLibrary.load(from: URL(fileURLWithPath: $0)) } ?? VoiceLibrary()
    let tracker = LiveSpeakerTracker(library: library, myName: opt("--name") ?? "Me")
    var t0 = Date()
    try await tracker.load()
    print("load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
    let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: args[2]))
    t0 = Date()
    var events: [LiveSpeakerEvent] = []
    var timed: [(at: Double, event: LiveSpeakerEvent)] = []   // audio time each event arrived
    var i = 0
    while i < samples.count {
        let got = await tracker.feed(Array(samples[i..<min(i + 1600, samples.count)]))
        i += 1600
        events += got
        timed += got.map { (Double(i) / 16000, $0) }
    }
    events += await tracker.finish()
    // --no-voice: drops the per-turn voice matches from the comparison, to score the slot names alone.
    if args.contains("--no-voice") { timed.removeAll { if case .voice = $0.event { return true } else { return false } } }
    // --compare <transcript.md>: labels each others line as the live view would have when the
    // line was written (its start + 3 s), against the transcript's final speaker.
    if let md = opt("--compare") {
        let mine = opt("--name") ?? "Me"
        let all = MeetingFile.lines(of: URL(fileURLWithPath: md))
        let lines = all.filter { $0.speaker != mine }
        // Scored twice: at the line's start + 3 s (the earlier baseline), and when the app writes
        // it: after its last word and the echo window (the line's end is the next line's start,
        // at most 5 s on).
        for (title, when) in [("at start + 3 s", { (l: TranscriptLine, end: Double) in l.start + 3 }),
                              ("when written", { (l: TranscriptLine, end: Double) in end + EchoDeduper.window })] {
            var live = LiveSpeakers()
            var k = 0
            var agree: [String: (ok: Int, all: Int)] = [:]
            var confusion: [String: [String: Int]] = [:]
            var display: [String] = []   // as the window shows each line, renamed when its slot is named
            for (n, l) in lines.enumerated() {
                let end = max(min(n + 1 < lines.count ? lines[n + 1].start : l.start + 5, l.start + 5), l.start + 0.5)
                let shown = when(l, end)
                while k < timed.count, timed[k].at <= shown {
                    switch timed[k].event {
                    case let .turns(t): live.add(t)
                    case let .named(slot, name):
                        if let old = live.name(slot: slot, as: name) { display = display.map { $0 == old ? name : $0 } }
                    case let .voice(slot, start, end, name): live.voice(slot: slot, start: start, end: end, name: name)
                    }
                    k += 1
                }
                let got = live.label(start: l.start, end: end) ?? "Others"
                display.append(got)
                agree[l.speaker, default: (0, 0)].all += 1
                if got == l.speaker { agree[l.speaker]!.ok += 1 }
                // --misses: each wrong label, with the line's time and length.
                else if args.contains("--misses") {
                    // Speech per slot during the line, the voice matches overlapping it, and
                    // seconds where two slots spoke at once.
                    var per: [String: Double] = [:]
                    var spans: [(Double, Double, String)] = []
                    var voices: [String] = []
                    for (at, e) in timed where at <= shown {
                        if case let .turns(ts) = e { for t in ts {
                            let o = min(end, t.end) - max(l.start, t.start)
                            if o > 0 { per[t.speaker, default: 0] += o; spans.append((max(l.start, t.start), min(end, t.end), t.speaker)) }
                        } }
                        if case let .voice(slot, vs, ve, name) = e, min(end, ve) - max(l.start, vs) > 0 { voices.append("\(slot):\(name)") }
                    }
                    var both = 0.0
                    for a in spans { for b in spans where b.2 > a.2 { both += max(0, min(a.1, b.1) - max(a.0, b.0)) } }
                    let slots = per.sorted { $0.key < $1.key }.map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: ", ")
                    print(String(format: "    %6.1f s (%.1f s)  %@ shown as %@  | slots [%@] overlap %.1f s | voice %@", l.start, end - l.start,
                                 l.speaker, got, slots, both, Set(voices).sorted().joined(separator: " ")))
                }
                confusion[l.speaker, default: [:]][got, default: 0] += 1
            }
            while k < timed.count {   // the names that come later rename earlier lines
                if case let .named(slot, name) = timed[k].event, let old = live.name(slot: slot, as: name) {
                    display = display.map { $0 == old ? name : $0 }
                }
                k += 1
            }
            let renamed = zip(display, lines).filter { $0 == $1.speaker }.count
            print("labelled \(title): \(agree.values.map(\.ok).reduce(0, +))/\(lines.count); after later names: \(renamed)/\(lines.count)")
            for (who, a) in agree.sorted(by: { $0.key < $1.key }) {
                print("  \(who): \(a.ok)/\(a.all); shown as \(confusion[who]!.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
            }
        }
        for (at, e) in timed { if case let .named(slot, name) = e { print(String(format: "  %6.0f s: slot %@ named %@", at, slot, name)) } }
        // Each voice match (every re-check of a turn counts) against the transcript line at the
        // middle of its stretch.
        var voiceTally: [String: [String: Int]] = [:]
        var late: [Double] = []
        for (at, e) in timed {
            guard case let .voice(_, start, end, name) = e else { continue }
            let mid = (start + end) / 2
            let truth = all.last { $0.start <= mid }?.speaker ?? "?"   // your lines too
            voiceTally[name, default: [:]][truth, default: 0] += 1
            late.append(at - end)
        }
        print("voice matches: \(late.count), arriving \(String(format: "%.1f", late.sorted().dropFirst(late.count / 2).first ?? 0)) s after their stretch (median)")
        for (name, t) in voiceTally.sorted(by: { $0.key < $1.key }) {
            print("  matched \(name): " + t.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        }
        exit(0)
    }
    print(String(format: "%.1f s of audio in %.2f s", Double(samples.count) / 16000, Date().timeIntervalSince(t0)))
    for e in events {
        switch e {
        case let .turns(ts): for t in ts { print(String(format: "  %7.2f–%7.2f  slot %@", t.start, t.end, t.speaker)) }
        case let .named(slot, name): print("  slot \(slot) is \(name)")
        case let .voice(slot, start, end, name): print(String(format: "  %7.2f–%7.2f  slot %@ voice %@", start, end, slot, name))
        }
    }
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
