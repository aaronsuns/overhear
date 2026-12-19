import AVFoundation
import Foundation
import OverhearASR
import OverhearAudio
import OverhearCore

/// Runs one recording at a time: capture → 16 kHz track files and live transcription →
/// merged transcript → Markdown file.
@MainActor
public final class MeetingController: ObservableObject {
    public enum State: Equatable {
        case idle
        case starting
        case recording(since: Date, fileURL: URL)
        case stopping
    }

    public typealias Sources = (me: any CaptureSource, others: any CaptureSource, app: String)

    @Published public private(set) var state: State = .idle
    @Published public private(set) var lines: [TranscriptLine] = []
    @Published public private(set) var pending: [Segment] = []
    @Published public private(set) var error: String?

    public var settings: Settings
    private let makeSources: @MainActor () -> Sources
    private let makeTranscriber: @MainActor (Track) async throws -> any Transcriber
    private let version: String
    private let now: () -> Date

    private var transcript = Transcript(myName: "Me")
    private var writer: MarkdownWriter?
    private var info: MeetingInfo?
    private var sources: Sources?
    private var transcribers: [Track: any Transcriber] = [:]
    private var trackFiles: [TrackFile] = []
    private var pumps: [Task<Void, Never>] = []
    private var listeners: [Task<Void, Never>] = []
    private var ticker: Task<Void, Never>?
    private var lastSpeech: Date?

    public init(
        settings: Settings,
        makeSources: @escaping @MainActor () -> Sources,
        makeTranscriber: @escaping @MainActor (Track) async throws -> any Transcriber,
        version: String,
        now: @escaping () -> Date = Date.init
    ) {
        self.settings = settings
        self.makeSources = makeSources
        self.makeTranscriber = makeTranscriber
        self.version = version
        self.now = now
    }

    public var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    public func start(title: String?) async {
        guard state == .idle else { return }
        state = .starting
        error = nil
        lines = []
        pending = []
        transcript = Transcript(myName: settings.myName)
        let start = now()

        do {
            let src = makeSources()
            var meetingInfo = MeetingInfo(
                title: title?.trimmingCharacters(in: .whitespaces).isEmpty == false ? title! : "Meeting",
                start: start, end: nil, app: src.app, languages: [], attendees: [],
                speakers: [settings.myName, transcript.othersName], model: settings.asrModel,
                version: version, status: .live)
            let url = MeetingFile.url(in: settings.outputFolder, info: meetingInfo)
            let w = try MarkdownWriter(url: url, info: meetingInfo)

            // Load the speech models first: audio captured while they load would queue up and
            // shift that track's clock. Both tracks' time 0 is the moment capture starts.
            var ready: [(Track, any CaptureSource, any Transcriber)] = []
            for (track, source) in [(Track.me, src.me), (Track.others, src.others)] {
                ready.append((track, source, try await makeTranscriber(track)))
            }
            let captureStart = now()
            for (track, _, t) in ready { try await t.start(track: track, meetingStart: captureStart) }
            meetingInfo.start = captureStart

            // Starting capture can wait on a macOS permission dialog; keep the UI responsive.
            let others = src.others, me = src.me
            try await Task.detached { try others.start() }.value
            if src.others.isSystemWide { meetingInfo.app = "system audio" }
            do {
                try await Task.detached { try me.start() }.value
            } catch {
                src.others.stop()
                throw error
            }
            sources = src
            writer = w
            info = meetingInfo

            let stem = url.deletingPathExtension().lastPathComponent
            let audioDir = settings.audioFolder
            for (track, source, t) in ready {
                transcribers[track] = t
                let file = try TrackFile(url: audioDir.appendingPathComponent("\(stem)-\(track.rawValue).caf"))
                trackFiles.append(file)
                pumps.append(Self.pump(source: source, file: file, transcriber: t))
                listeners.append(Task { [weak self] in
                    for await seg in t.segments { self?.handle(seg) }
                })
                listeners.append(Task { for await _ in source.restarts {} })
            }
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    self?.tick()
                    await self?.checkAutoStop()
                }
            }
            lastSpeech = captureStart
            state = .recording(since: start, fileURL: url)
        } catch {
            self.error = "Could not start recording: \(error)"
            await teardown(deleteAudio: true)
            state = .idle
        }
    }

    public func stop() async {
        guard case .recording = state else { return }
        state = .stopping
        ticker?.cancel()
        sources?.me.stop()
        sources?.others.stop()
        for p in pumps { await p.value }
        for t in transcribers.values {
            do { try await t.finish() } catch { self.error = "Transcription failed: \(error)" }
        }
        for l in listeners { await l.value }
        write(transcript.flushAll())
        pending = []
        if var i = info {
            i.end = now()
            i.status = .final
            do { try writer?.finish(info: i) } catch { self.error = "Could not finish the transcript file: \(error)" }
        }
        let files = trackFiles.map(\.url)
        await teardown(deleteAudio: settings.keepAudioDays <= 0)
        if settings.keepAudioDays > 0 { await Self.compress(files) }
        AudioRetention.sweep(folder: settings.audioFolder, keepDays: settings.keepAudioDays)
        state = .idle
    }

    /// Stops the recording if a limit in the settings has been reached.
    func checkAutoStop() async {
        guard case .recording = state, let start = info?.start else { return }
        let t = now()
        guard let why = AutoStop.reason(
            elapsed: t.timeIntervalSince(start), sinceSpeech: t.timeIntervalSince(lastSpeech ?? start),
            quietMinutes: settings.stopAfterQuietMinutes, maxMinutes: settings.maxRecordingMinutes)
        else { return }
        info?.stoppedBy = why
        await stop()
    }

    private func handle(_ seg: Segment) {
        if !seg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastSpeech = now() }
        _ = transcript.add(seg)
        pending = transcript.pending
        tick()
    }

    private func tick() {
        guard let start = info?.start else { return }
        write(transcript.flush(now: now().timeIntervalSince(start)))
    }

    private func write(_ new: [TranscriptLine]) {
        guard !new.isEmpty else { return }
        lines.append(contentsOf: new)
        do { try writer?.append(new) } catch { self.error = "Could not write the transcript: \(error)" }
    }

    private func teardown(deleteAudio: Bool) async {
        sources?.me.stop()
        sources?.others.stop()
        for f in trackFiles {
            f.close()
            if deleteAudio { try? FileManager.default.removeItem(at: f.url) }
        }
        sources = nil
        writer = nil
        info = nil
        transcribers = [:]
        trackFiles = []
        pumps = []
        listeners = []
        ticker = nil
        lastSpeech = nil
    }

    /// Replaces each finished track file with its compressed copy, off the main thread.
    /// If compressing fails the original stays, so no audio is lost.
    private nonisolated static func compress(_ files: [URL]) async {
        await Task.detached(priority: .utility) {
            for caf in files where FileManager.default.fileExists(atPath: caf.path) {
                let m4a = caf.deletingPathExtension().appendingPathExtension("m4a")
                if (try? AudioCompressor.compress(caf, to: m4a)) != nil {
                    try? FileManager.default.removeItem(at: caf)
                }
            }
        }.value
    }

    /// Moves one source's audio, off the main thread, to its track file and its transcriber.
    private nonisolated static func pump(source: any CaptureSource, file: TrackFile,
                                         transcriber: any Transcriber) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            let resampler = Resampler()
            for await buffer in source.buffers {
                let mono = resampler.to16kMono(buffer)
                try? file.write(mono)
                await transcriber.feed(mono)
            }
            let tail = resampler.flush()
            try? file.write(tail)
            if tail.frameLength > 0 { await transcriber.feed(tail) }
        }
    }
}
