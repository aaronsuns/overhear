import Foundation
import OverhearASR
import OverhearCore

/// Runs the after-the-meeting pass on finished recordings, one at a time, never while a
/// meeting is being recorded. A file still marked `processing` at launch (the app quit
/// during the pass) is processed again.
@MainActor
public final class FinalPassQueue: ObservableObject {
    public typealias Process = @Sendable (_ me: URL?, _ others: URL?, _ myName: String) async throws
        -> (lines: [TranscriptLine], speakers: [String])

    /// The transcript being processed, if any.
    @Published public private(set) var current: URL?

    private let settings: @MainActor () -> Settings
    private let isRecording: @MainActor () -> Bool
    private let process: Process
    private let pollSeconds: Double
    private var queue: [URL] = []
    private var worker: Task<Void, Never>?

    public init(settings: @escaping @MainActor () -> Settings, isRecording: @escaping @MainActor () -> Bool,
                process: @escaping Process, pollSeconds: Double = 5) {
        self.settings = settings
        self.isRecording = isRecording
        self.process = process
        self.pollSeconds = pollSeconds
    }

    public func enqueue(_ transcript: URL) {
        guard !queue.contains(transcript), current != transcript else { return }
        queue.append(transcript)
        if worker == nil {
            worker = Task { [weak self] in
                await self?.drain()
            }
        }
    }

    /// Queues every transcript in `folder` still marked `processing`.
    public func resumeUnfinished(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in files.sorted(by: { $0.path < $1.path })
        where f.pathExtension == "md" && MeetingFile.status(of: f) == .processing {
            enqueue(f)
        }
    }

    /// Waits until the queue is empty.
    func idle() async {
        while let w = worker { await w.value }
    }

    private func drain() async {
        while !queue.isEmpty {
            while isRecording() {
                try? await Task.sleep(nanoseconds: UInt64(pollSeconds * 1_000_000_000))
            }
            let url = queue.removeFirst()
            current = url
            await run(url)
            current = nil
        }
        worker = nil
    }

    private func run(_ url: URL) async {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let s = settings()
        let audio = audioFiles(for: url, in: s.audioFolder)
        let final = ["status": MeetingInfo.Status.final.rawValue]
        if audio.me == nil && audio.others == nil {
            try? MeetingFile.rewrite(url: url, lines: nil,
                                     set: final.merging(["final_pass_error": MeetingFile.yamlString("audio not found")]) { $1 })
            return
        }
        do {
            let r = try await process(audio.me, audio.others, s.myName)
            if r.lines.isEmpty {
                // Nothing recognised: keep what the live pass wrote.
                try? MeetingFile.rewrite(url: url, lines: nil, set: final)
            } else {
                try? MeetingFile.rewrite(url: url, lines: r.lines, set: final.merging([
                    "speakers": MeetingFile.yamlList(r.speakers),
                    "model": MeetingFile.yamlString(FinalPass.modelName),
                ]) { $1 })
            }
        } catch {
            try? MeetingFile.rewrite(url: url, lines: nil,
                                     set: final.merging(["final_pass_error": MeetingFile.yamlString("\(error)")]) { $1 })
        }
        if s.keepAudioDays == 0 {
            for f in [audio.me, audio.others].compactMap({ $0 }) { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// `<audioFolder>/<stem>-me.m4a` (or `.caf` if compressing failed) and the same for others.
    private func audioFiles(for transcript: URL, in folder: URL) -> (me: URL?, others: URL?) {
        let stem = transcript.deletingPathExtension().lastPathComponent
        func find(_ track: String) -> URL? {
            ["m4a", "caf"].map { folder.appendingPathComponent("\(stem)-\(track).\($0)") }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        return (find("me"), find("others"))
    }
}
