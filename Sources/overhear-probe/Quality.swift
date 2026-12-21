import AVFoundation
import FluidAudio
import Foundation
import OverhearASR
import OverhearCore

/// The speaking quality test: scripted meetings are spoken with macOS's say voices, run through
/// the after-meeting pass and the live speaker tracker, and scored against the script.
enum Quality {
    struct Line { let voice: String; let text: String; var start = 0.0; var end = 0.0 }

    struct Limits: Codable {
        var maxWordErrorRate: Double
        var minSpeakerAccuracy: Double
        var minLiveSpeakerAccuracy: Double
    }

    struct Result: Codable {
        let script: String
        let seconds: Double
        let wordErrorRate: Double
        let speakerAccuracy: Double
        let liveSpeakerAccuracy: Double
        let speakers: Int
        let speakersFound: Int
        let processingSeconds: Double
    }

    static let sampleRate = 16000.0
    static let gap = 0.8   // silence between turns

    /// overhear-probe quality [--scripts dir] [--limits file] [--report file.json]
    static func run(_ args: [String]) async throws -> Int32 {
        func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let dir = URL(fileURLWithPath: opt("--scripts") ?? "Tests/Quality", relativeTo: root)
        let limits = try JSONDecoder().decode(Limits.self, from: Data(contentsOf:
            URL(fileURLWithPath: opt("--limits") ?? dir.appendingPathComponent("limits.json").path, relativeTo: root)))
        let scripts = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "txt" }.sorted { $0.path < $1.path }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-quality-\(getpid())")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        var results: [Result] = []
        for script in scripts {
            let name = script.deletingPathExtension().lastPathComponent
            var lines = try parse(script)
            let audio = work.appendingPathComponent("\(name).wav")
            let samples = try speak(&lines, into: audio, work: work)
            let t0 = Date()

            let pass = FinalPass()
            let r = try await pass.run(me: nil, others: audio, myName: "Me")
            await pass.unload()
            let reference = lines.map(\.text).joined(separator: " ")
            let hypothesis = r.lines.map(\.text).joined(separator: " ")
            let wer = QualityScore.wordErrorRate(reference: reference, hypothesis: hypothesis)
            let labels = QualityScore.lineLabels(script: lines.map(\.text),
                                                 transcript: r.lines.map { (speaker: $0.speaker, text: $0.text) })
            let final = QualityScore.speakerAccuracy(truth: lines.map(\.voice), labels: labels)

            let live = try await liveLabels(samples, lines: lines)
            let liveScore = QualityScore.speakerAccuracy(truth: lines.map(\.voice), labels: live)

            let result = Result(script: name, seconds: Double(samples.count) / sampleRate, wordErrorRate: wer,
                                speakerAccuracy: final.accuracy, liveSpeakerAccuracy: liveScore.accuracy,
                                speakers: Set(lines.map(\.voice)).count, speakersFound: r.speakers.count,
                                processingSeconds: Date().timeIntervalSince(t0))
            results.append(result)
            print(String(format: "%@: %.0f s of speech, words wrong %.1f%%, speakers right %.0f%% (%d of %d found), live %.0f%%, took %.0f s",
                         name, result.seconds, wer * 100, final.accuracy * 100, result.speakersFound, result.speakers,
                         liveScore.accuracy * 100, result.processingSeconds))
            for (l, got) in zip(lines, labels) where got.flatMap({ final.mapping[$0] }) != l.voice {
                print("   wrong speaker: \(l.voice) said \"\(l.text.prefix(50))…\", got \(got ?? "nothing")")
            }
        }

        if let out = opt("--report") {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(results).write(to: URL(fileURLWithPath: out, relativeTo: root))
        }
        if let summary = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"],
           let h = FileHandle(forWritingAtPath: summary) {
            var md = "### Speaking quality\n\n| Script | Speech | Words wrong | Speakers right | Live speakers right |\n|---|---|---|---|---|\n"
            for r in results {
                md += String(format: "| %@ | %.0f s | %.1f%% | %.0f%% (%d of %d found) | %.0f%% |\n", r.script, r.seconds,
                             r.wordErrorRate * 100, r.speakerAccuracy * 100, r.speakersFound, r.speakers, r.liveSpeakerAccuracy * 100)
            }
            md += String(format: "\nLimits: words wrong at most %.0f%%, speakers right at least %.0f%%, live at least %.0f%%.\n",
                         limits.maxWordErrorRate * 100, limits.minSpeakerAccuracy * 100, limits.minLiveSpeakerAccuracy * 100)
            h.seekToEndOfFile()
            h.write(Data(md.utf8))
            try? h.close()
        }
        var failures: [String] = []
        for r in results {
            if r.wordErrorRate > limits.maxWordErrorRate {
                failures.append(String(format: "%@: words wrong %.1f%% > %.1f%%", r.script, r.wordErrorRate * 100, limits.maxWordErrorRate * 100))
            }
            if r.speakerAccuracy < limits.minSpeakerAccuracy {
                failures.append(String(format: "%@: speakers right %.0f%% < %.0f%%", r.script, r.speakerAccuracy * 100, limits.minSpeakerAccuracy * 100))
            }
            if r.liveSpeakerAccuracy < limits.minLiveSpeakerAccuracy {
                failures.append(String(format: "%@: live speakers right %.0f%% < %.0f%%", r.script, r.liveSpeakerAccuracy * 100, limits.minLiveSpeakerAccuracy * 100))
            }
        }
        if failures.isEmpty { print("quality: all within limits"); return 0 }
        failures.forEach { print("quality: \($0)") }
        return 1
    }

    static func parse(_ url: URL) throws -> [Line] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { raw in
            let s = raw.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty, !s.hasPrefix("#"), let colon = s.firstIndex(of: ":") else { return nil }
            return Line(voice: String(s[..<colon]).trimmingCharacters(in: .whitespaces),
                        text: String(s[s.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        }
    }

    /// Speaks each line with its voice, joins them with a short silence into one 16 kHz file,
    /// and notes where each line starts and ends.
    static func speak(_ lines: inout [Line], into out: URL, work: URL) throws -> [Float] {
        var all: [Float] = Array(repeating: 0, count: Int(gap * sampleRate))
        for i in lines.indices {
            let f = work.appendingPathComponent("line\(i).wav")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", lines[i].voice, "--file-format=WAVE", "--data-format=LEF32@16000", "-o", f.path, lines[i].text]
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw NSError(domain: "quality", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "say failed for voice \(lines[i].voice); is it installed?"]) }
            let file = try AVAudioFile(forReading: f)
            let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buf)
            let n = Int(buf.frameLength)
            lines[i].start = Double(all.count) / sampleRate
            all += UnsafeBufferPointer(start: buf.floatChannelData![0], count: n)
            lines[i].end = Double(all.count) / sampleRate
            all += Array(repeating: 0, count: Int(gap * sampleRate))
        }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: out, settings: format.settings)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(all.count))!
        buf.frameLength = AVAudioFrameCount(all.count)
        all.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: all.count) }
        try file.write(from: buf)
        return all
    }

    /// The label the live view gives each line when it writes it: after the line ends and the
    /// echo window has passed, with the tracker's events up to then.
    static func liveLabels(_ samples: [Float], lines: [Line]) async throws -> [String?] {
        let tracker = LiveSpeakerTracker(library: VoiceLibrary(), myName: "Me")
        try await tracker.load()
        var timed: [(at: Double, event: LiveSpeakerEvent)] = []
        var i = 0
        while i < samples.count {
            let got = await tracker.feed(Array(samples[i..<min(i + 1600, samples.count)]))
            i += 1600
            timed += got.map { (Double(i) / sampleRate, $0) }
        }
        timed += await tracker.finish().map { (Double(samples.count) / sampleRate, $0) }
        var live = LiveSpeakers()
        var k = 0
        return lines.map { l in
            while k < timed.count, timed[k].at <= l.end + EchoDeduper.window {
                switch timed[k].event {
                case let .turns(t): live.add(t)
                case let .named(slot, name): live.name(slot: slot, as: name)
                case let .voice(slot, start, end, name): live.voice(slot: slot, start: start, end: end, name: name)
                }
                k += 1
            }
            return live.label(start: l.start, end: l.end)
        }
    }
}
