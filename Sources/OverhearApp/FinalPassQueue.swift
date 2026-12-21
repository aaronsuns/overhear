import Foundation
import OverhearASR
import OverhearCore

/// Runs the after-the-meeting pass on finished recordings, one at a time, never while a
/// meeting is being recorded. A file still marked `processing` at launch (the app quit
/// during the pass) is processed again.
@MainActor
public final class FinalPassQueue: ObservableObject {
    public typealias Process = @Sendable (_ me: URL?, _ others: URL?, _ myName: String) async throws
        -> FinalResult

    /// The transcript being processed, if any. While a meeting is recorded the pass waits,
    /// and one already running is stopped and run again afterwards.
    @Published public private(set) var current: URL?

    private let settings: @MainActor () -> Settings
    private let isRecording: @MainActor () -> Bool
    private let process: Process
    private let pollSeconds: Double
    private let voicesFolder: URL
    private let event: @MainActor (Date) -> MeetingEvent?
    /// Told which voices the calendar renamed, so the library can follow.
    public var onRenamed: @MainActor ([String: String]) -> Void
    private var queue: [URL] = []
    private var worker: Task<Void, Never>?

    public init(settings: @escaping @MainActor () -> Settings, isRecording: @escaping @MainActor () -> Bool,
                process: @escaping Process, voicesFolder: URL = VoiceLibrary.meetingsFolder, pollSeconds: Double = 5,
                event: @escaping @MainActor (Date) -> MeetingEvent? = { _ in nil },
                onRenamed: @escaping @MainActor ([String: String]) -> Void = { _ in }) {
        self.settings = settings
        self.event = event
        self.onRenamed = onRenamed
        self.isRecording = isRecording
        self.process = process
        self.pollSeconds = pollSeconds
        self.voicesFolder = voicesFolder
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

    /// The app is quitting normally: the pass in progress didn't crash it, so it runs again at
    /// the next launch.
    public func prepareForQuit() {
        guard let url = current else { return }
        try? MeetingFile.rewrite(url: url, lines: nil, set: [:], remove: [Self.attemptField])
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

    /// The title a meeting gets when no calendar event named it.
    static let untitled = "Meeting"

    /// Marks a file whose pass has started; still there at launch means the pass took the app down.
    static let attemptField = "final_pass_attempts"

    private func run(_ url: URL) async {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let s = settings()
        let audio = audioFiles(for: url, in: s.audioFolder)
        let final = ["status": MeetingInfo.Status.final.rawValue]
        func giveUp(_ why: String) {
            try? MeetingFile.rewrite(url: url, lines: nil,
                                     set: final.merging(["final_pass_error": MeetingFile.yamlString(why)]) { $1 },
                                     remove: [Self.attemptField])
        }
        if audio.me == nil && audio.others == nil { return giveUp("audio not found") }
        // Don't run a pass that crashed the app again: it would crash at every launch.
        if MeetingFile.field(Self.attemptField, of: url) != nil {
            return giveUp("the pass stopped overhear last time, so it was not run again")
        }
        try? MeetingFile.rewrite(url: url, lines: nil, set: [Self.attemptField: "1"])
        // Voices of an earlier meeting with the same file name must not be offered for this one.
        let voicesURL = MeetingVoices.url(for: url, in: voicesFolder)
        try? fm.removeItem(at: voicesURL)

        // Runs until done; stopped when a meeting starts (it runs again afterwards) or the
        // transcript is deleted.
        let process = process
        let job = Task { try await process(audio.me, audio.others, s.myName) }
        let watch = Task { [pollSeconds, isRecording] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(pollSeconds * 1_000_000_000))
                if Task.isCancelled { return }
                if isRecording() || !fm.fileExists(atPath: url.path) { job.cancel(); return }
            }
        }
        let result = await job.result
        watch.cancel()
        guard fm.fileExists(atPath: url.path) else { return }   // discarded meanwhile

        // The calendar event at the meeting's start fills a missing title and attendees, and
        // turns first names into the attendees' full names.
        let found = MeetingFile.start(of: url).flatMap(event)
        var fromCalendar: [String: String] = [:]
        if let e = found {
            if MeetingFile.field("title", of: url) == MeetingFile.yamlString(Self.untitled),
               !e.title.trimmingCharacters(in: .whitespaces).isEmpty {
                fromCalendar["title"] = MeetingFile.yamlString(e.title)
            }
            if MeetingFile.field("attendees", of: url) == "[]", !e.attendees.isEmpty {
                fromCalendar["attendees"] = MeetingFile.yamlList(e.attendees)
            }
        }

        switch result {
        case let .success(r) where r.lines.isEmpty:
            // Nothing recognised: keep what the live pass wrote.
            try? MeetingFile.rewrite(url: url, lines: nil, set: final.merging(fromCalendar) { $1 }, remove: [Self.attemptField])
        case let .success(raw):
            let (r, renames) = MeetingNames.complete(raw, attendees: found?.attendees ?? [], myName: s.myName)
            try? MeetingFile.rewrite(url: url, lines: r.lines, set: final.merging([
                "speakers": MeetingFile.yamlList(r.speakers),
                "model": MeetingFile.yamlString(FinalPass.modelName),
            ]) { $1 }.merging(fromCalendar) { $1 }, remove: [Self.attemptField])
            if !renames.isEmpty { onRenamed(renames) }
            // Kept so the speakers can be named afterwards.
            if !r.voices.isEmpty {
                let voices = r.voices.keys.sorted().map { MeetingVoice(id: $0, label: $0, embedding: r.voices[$0]!) }
                try? MeetingVoices.save(voices, to: voicesURL)
            }
        case .failure where job.isCancelled:
            // A meeting started: try again once it is over.
            try? MeetingFile.rewrite(url: url, lines: nil, set: [:], remove: [Self.attemptField])
            queue.insert(url, at: 0)
            return
        case let .failure(error):
            giveUp("\(error)")
        }
        SpeakerNaming.sweep(outputFolder: s.outputFolder, voicesFolder: voicesFolder)
        if s.keepAudioDays == 0 {
            for f in [audio.me, audio.others].compactMap({ $0 }) { try? fm.removeItem(at: f) }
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
