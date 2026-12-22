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

    /// Who started the current recording.
    public enum Origin: Sendable { case manual, auto }
    /// Why a recording stopped: the user (Stop, Quit) or a limit (quiet spell, length).
    public enum StopReason: Sendable { case user, limit }
    /// The last finished recording: who started it, why it stopped, and a count that grows
    /// with each one, so a watcher can tell a new stop from one it has seen.
    public struct LastStop: Equatable, Sendable {
        public let origin: Origin
        public let reason: StopReason
        public let count: Int
    }

    public typealias Sources = (me: any CaptureSource, others: any CaptureSource, app: String)

    @Published public private(set) var state: State = .idle
    @Published public private(set) var lines: [TranscriptLine] = []
    @Published public private(set) var pending: [Segment] = []
    @Published public private(set) var error: String?
    /// What is wrong with capture right now (a microphone that went away); nil when fine.
    @Published public private(set) var problem: String?
    /// Who started the recording in progress; nil when idle.
    @Published public private(set) var startedBy: Origin?
    @Published public private(set) var lastStop: LastStop?
    /// The transcript file of the recording in progress or being finished.
    public private(set) var currentURL: URL?
    /// Called with the transcript file when a kept recording has finished and waits for the
    /// after-the-meeting pass (`speakersAfterMeeting`). Not called for discarded recordings.
    public var onFinished: ((URL) -> Void)?
    private var stopReason: StopReason = .user

    public var settings: Settings
    private let makeSources: @MainActor () -> Sources
    private let makeTranscriber: @MainActor (Track) async throws -> any Transcriber
    /// Makes and loads the live speaker tracker for a meeting (given your name); nil: no live labels.
    public typealias MakeSpeakerTracker = @Sendable (_ myName: String) async throws -> any SpeakerTracking
    private let makeSpeakerTracker: MakeSpeakerTracker?
    /// How long stopping waits for the tracker's last turns.
    private let trackerFinishLimit: Double
    private let version: String
    private let now: @Sendable () -> Date

    private var transcript = Transcript(myName: "Me")
    private var writer: MarkdownWriter?
    private var info: MeetingInfo?
    private var sources: Sources?
    private var transcribers: [Track: any Transcriber] = [:]
    private var trackFiles: [TrackFile] = []
    private var pumps: [Task<Void, Never>] = []
    private var listeners: [Task<Void, Never>] = []
    private var segmentListeners: [Track: Task<Void, Never>] = [:]
    private var stopTask: Task<Void, Never>?
    /// Set while discarding: the recording's audio is deleted, not kept.
    private var discarding = false
    private var ticker: Task<Void, Never>?
    private var lastSpeech: Date?
    /// Live speaker labels of the recording in progress; nil when not tracking.
    private var liveSpeakers: LiveSpeakers?
    private var trackerQueue: TrackerFeed?
    private var trackerTask: Task<Void, Never>?
    /// Counts recordings, so events from an old recording's tracker are ignored.
    private var recordingID = 0

    public init(
        settings: Settings,
        makeSources: @escaping @MainActor () -> Sources,
        makeTranscriber: @escaping @MainActor (Track) async throws -> any Transcriber,
        makeSpeakerTracker: MakeSpeakerTracker? = nil,
        trackerFinishLimit: Double = 5,
        version: String,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.settings = settings
        self.makeSources = makeSources
        self.makeTranscriber = makeTranscriber
        self.makeSpeakerTracker = makeSpeakerTracker
        self.trackerFinishLimit = trackerFinishLimit
        self.version = version
        self.now = now
    }

    public var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    public func start(title: String?, origin: Origin = .manual) async {
        guard state == .idle else { return }
        state = .starting
        startedBy = origin
        error = nil
        problem = nil
        lines = []
        pending = []
        transcript = Transcript(myName: settings.myName)
        let start = now()

        do {
            let src = makeSources()
            var meetingInfo = MeetingInfo(
                title: title?.trimmingCharacters(in: .whitespaces).isEmpty == false ? title! : FinalPassQueue.untitled,
                start: start, end: nil, app: src.app, languages: [], attendees: [],
                speakers: [settings.myName, transcript.othersName], model: settings.asrModel,
                version: version, status: .live)
            let url = MeetingFile.url(in: settings.outputFolder, info: meetingInfo)
            let w = try MarkdownWriter(url: url, info: meetingInfo)
            currentURL = url

            // Load the speech models first: audio captured while they load would queue up and
            // shift that track's clock. Both tracks' time 0 is the moment capture starts.
            var ready: [(Track, any CaptureSource, any Transcriber)] = []
            for (track, source) in [(Track.me, src.me), (Track.others, src.others)] {
                ready.append((track, source, try await makeTranscriber(track)))
            }
            for (track, _, t) in ready { try await t.start(track: track) }
            let captureStart = now()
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
            let trackerFeed = startSpeakerTracker()
            for (track, source, t) in ready {
                transcribers[track] = t
                let file = try TrackFile(url: audioDir.appendingPathComponent("\(stem)-\(track.rawValue).caf"))
                trackFiles.append(file)
                let clock = now
                pumps.append(Self.pump(
                    source: source, file: file, transcriber: t, also: track == .others ? trackerFeed : nil,
                    elapsed: { clock().timeIntervalSince(captureStart) },
                    onWriteError: { [weak self] message in
                        Task { @MainActor in self?.error = "Could not save the audio: \(message)" }
                    }))
                segmentListeners[track] = Task { [weak self] in
                    for await seg in t.segments { self?.handle(seg) }
                }
                // Gaps after a restart are filled in the pump; nothing else to do here.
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
            // Don't leave an empty "live" file behind for a recording that never began.
            if let u = currentURL { try? FileManager.default.removeItem(at: u) }
            currentURL = nil
            await teardown(deleteAudio: true)
            startedBy = nil
            state = .idle
        }
    }

    /// Stops and finishes the recording. A second call while stopping waits for the first.
    /// The work runs in its own task, so a cancelled caller (the auto-stop ticker, a quitting
    /// app) can't cut the transcript short.
    public func stop(reason: StopReason = .user) async {
        if let t = stopTask { await t.value; return }
        guard case .recording = state else { return }
        state = .stopping
        stopReason = reason
        let t = Task { await self.finishRecording() }
        stopTask = t
        await t.value
        stopTask = nil
    }

    /// Stops the recording in progress and deletes its transcript and audio.
    public func discard() async {
        guard let url = currentURL, isRecording else { return }
        await discard(recording: url)
    }

    /// "Don't record this one" for the recording whose transcript is `url`: stops it if it is
    /// still going or finishing, then deletes its transcript and audio. Any other recording,
    /// including one in progress, is left alone.
    public func discard(recording url: URL) async {
        if currentURL == url, isBusy {
            discarding = true
            await stop()
            discarding = false
            lines = []
        }
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let stem = url.deletingPathExtension().lastPathComponent
        for track in ["me", "others"] {
            for ext in ["m4a", "caf"] {
                try? fm.removeItem(at: settings.audioFolder.appendingPathComponent("\(stem)-\(track).\(ext)"))
            }
        }
    }

    /// True while recording or finishing one.
    public var isBusy: Bool {
        switch state {
        case .idle: return false
        default: return true
        }
    }

    private func finishRecording() async {
        ticker?.cancel()
        sources?.me.stop()
        sources?.others.stop()
        for p in pumps { await p.value }
        for (track, t) in transcribers {
            do {
                try await t.finish()
            } catch {
                self.error = "Transcription failed: \(error)"
                segmentListeners[track]?.cancel()   // its stream may never end
            }
        }
        for l in segmentListeners.values { await l.value }
        for l in listeners { await l.value }
        await finishSpeakerTracker()
        write(transcript.flushAll(label: labeler))
        pending = []
        let handOver = settings.speakersAfterMeeting && !discarding
        let url = currentURL
        if var i = info {
            i.end = now()
            if liveSpeakers != nil {
                var seen = Set([settings.myName])
                let others = lines.map(\.speaker).filter { seen.insert($0).inserted }
                i.speakers = [settings.myName] + (others.isEmpty ? [transcript.othersName] : others)
            }
            i.status = handOver ? .processing : .final
            do { try writer?.finish(info: i, lines: lines) } catch { self.error = "Could not finish the transcript file: \(error)" }
        }
        let files = trackFiles.map(\.url)
        // The after-the-meeting pass needs the audio; it deletes it afterwards if none is kept.
        let keep = (settings.keepAudioDays > 0 || handOver) && !discarding
        await teardown(deleteAudio: !keep)
        if keep { await Self.compress(files) }
        if handOver, let url { onFinished?(url) }
        AudioRetention.sweep(folder: settings.audioFolder, keepDays: settings.keepAudioDays)
        if let origin = startedBy {
            lastStop = LastStop(origin: origin, reason: stopReason, count: (lastStop?.count ?? 0) + 1)
        }
        currentURL = nil
        startedBy = nil
        state = .idle
    }

    /// Stops the recording if a limit in the settings has been reached.
    func checkAutoStop() async {
        guard case .recording = state, let start = info?.start else { return }
        let t = now()
        guard let why = AutoStop.reason(
            elapsed: t.timeIntervalSince(start), sinceSpeech: t.timeIntervalSince(lastSpeech ?? start),
            // A detected meeting ends when the call ends; a quiet spell (a break, sleep) is not the end.
            quietMinutes: startedBy == .auto ? 0 : settings.stopAfterQuietMinutes,
            maxMinutes: settings.maxRecordingMinutes)
        else { return }
        info?.stoppedBy = why
        await stop(reason: .limit)
    }

    private func handle(_ seg: Segment) {
        if !seg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastSpeech = now() }
        let arrival = info.map { now().timeIntervalSince($0.start) }
        _ = transcript.add(seg, arrival: arrival)
        pending = transcript.pending
        tick()
    }

    /// Reads what the capture sources report as wrong.
    func refreshProblems() {
        guard let s = sources else { problem = nil; return }
        let p = [s.me.problem, s.others.problem].compactMap { $0 }
        problem = p.isEmpty ? nil : p.joined(separator: "; ")
    }

    func tick() {
        refreshProblems()
        guard let start = info?.start else { return }
        write(transcript.flush(now: now().timeIntervalSince(start), label: labeler))
    }

    private func write(_ new: [TranscriptLine]) {
        guard !new.isEmpty else { return }
        // Keep the live view in time order: a line that arrived late goes in its place.
        for l in new {
            let at = lines.lastIndex { $0.start <= l.start }.map { $0 + 1 } ?? 0
            lines.insert(l, at: at)
        }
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
        segmentListeners = [:]
        trackerQueue?.finish()
        trackerQueue = nil
        trackerTask?.cancel()
        trackerTask = nil
        liveSpeakers = nil
        ticker = nil
        problem = nil
        lastSpeech = nil
    }

    /// The label for an others line, while live speakers are tracked.
    private var labeler: ((TimeInterval, TimeInterval) -> String?)? {
        guard liveSpeakers != nil else { return nil }
        return { [unowned self] start, end in self.liveSpeakers?.label(start: start, end: end) }
    }

    /// Starts the live speaker tracker in the background when the setting is on and returns
    /// where the others audio goes. The tracker loads while audio queues up, so its clock
    /// starts with the recording. If it fails, lines stay `Others`.
    private func startSpeakerTracker() -> TrackerFeed? {
        guard settings.speakersLive, let make = makeSpeakerTracker else { return nil }
        recordingID += 1
        let id = recordingID
        liveSpeakers = LiveSpeakers()
        let queue = TrackerFeed()
        trackerQueue = queue
        let name = settings.myName
        // Same priority as the transcriber, so it keeps up with the meeting.
        trackerTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let tracker = try? await make(name) else {
                queue.giveUp()   // audio is no longer kept for it
                return
            }
            for await samples in queue.stream {
                queue.took(samples.count)
                if Task.isCancelled { break }
                let events = await tracker.feed(samples)
                if !events.isEmpty { await self?.apply(events, from: id) }
            }
            let last = await tracker.finish()
            if !Task.isCancelled { await self?.apply(last, from: id) }
        }
        return queue
    }

    private func apply(_ events: [LiveSpeakerEvent], from id: Int) {
        guard id == recordingID, liveSpeakers != nil else { return }
        for e in events {
            switch e {
            case let .turns(t): liveSpeakers?.add(t)
            case let .named(slot, name):
                // Lines shown before the voice was recognised get its name too.
                if let old = liveSpeakers?.name(slot: slot, as: name) {
                    lines = lines.map { $0.speaker == old ? TranscriptLine(start: $0.start, speaker: name, text: $0.text) : $0 }
                }
            case let .voice(slot, start, end, name): liveSpeakers?.voice(slot: slot, start: start, end: end, name: name)
            }
        }
    }

    /// Waits for the tracker's last turns, at most `trackerFinishLimit` seconds; not at all
    /// for a recording being discarded.
    private func finishSpeakerTracker() async {
        guard let task = trackerTask else { return }
        trackerQueue?.finish()
        if discarding { task.cancel(); return }
        // Waiting on a task's value can't be cancelled, so watch it finish instead.
        let done = DoneFlag()
        let watcher = Task.detached { await task.value; done.set() }
        let deadline = Date().addingTimeInterval(trackerFinishLimit)
        while !done.isSet, Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let timedOut = !done.isSet
        watcher.cancel()
        if timedOut { task.cancel() }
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
    ///
    /// The file is written as audio arrives; the transcriber is fed through its own queue, so a
    /// model that falls behind never holds up capture or loses audio. Gaps in capture are filled
    /// with silence so the track stays on the wall clock.
    private nonisolated static func pump(
        source: any CaptureSource, file: TrackFile, transcriber: any Transcriber,
        also: TrackerFeed?,
        elapsed: @escaping @Sendable () -> TimeInterval,
        onWriteError: @escaping @Sendable (String) -> Void
    ) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            let (toModel, modelQueue) = AsyncStream<AVAudioPCMBuffer>.makeStream()
            let feeder = Task.detached(priority: .userInitiated) {
                for await b in toModel { await transcriber.feed(b) }
            }
            var reported = false
            func save(_ b: AVAudioPCMBuffer) {
                guard b.frameLength > 0 else { return }
                do { try file.write(b) } catch {
                    if !reported { reported = true; onWriteError("\(error)") }
                }
                modelQueue.yield(b)
                if let also, let data = b.floatChannelData {
                    also.send(Array(UnsafeBufferPointer(start: data[0], count: Int(b.frameLength))))
                }
            }
            let resampler = Resampler()
            var gaps = GapFiller(rate: 16_000)
            for await buffer in source.buffers {
                let mono = resampler.to16kMono(buffer)
                var pad = gaps.silenceBefore(frames: Int(mono.frameLength), at: elapsed())
                while pad > 0 {
                    let n = min(pad, 16_000)
                    save(silence(frames: n, like: mono))
                    pad -= n
                }
                save(mono)
            }
            save(resampler.flush())
            modelQueue.finish()
            also?.finish()
            await feeder.value
        }
    }

    private nonisolated static func silence(frames: Int, like b: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let s = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(frames))!
        s.frameLength = AVAudioFrameCount(frames)
        memset(s.floatChannelData![0], 0, frames * 4)
        return s
    }
}

/// Set once from any thread.
private final class DoneFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func set() { lock.lock(); done = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return done }
}

/// The others audio on its way to the live speaker tracker. If the tracker falls too far
/// behind (it hangs, or its model is still downloading after many minutes), it is given up for
/// this meeting rather than letting audio pile up: dropping audio would put it out of step.
final class TrackerFeed: @unchecked Sendable {
    let stream: AsyncStream<[Float]>
    private let continuation: AsyncStream<[Float]>.Continuation
    private let limit: Int
    private let lock = NSLock()
    private var waiting = 0
    private var stopped = false
    private(set) var gaveUp = false

    /// Ten minutes of 16 kHz audio by default.
    init(limitSamples: Int = 16_000 * 600) {
        (stream, continuation) = AsyncStream.makeStream()
        limit = limitSamples
    }

    func send(_ samples: [Float]) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        waiting += samples.count
        if waiting > limit {
            stopped = true
            gaveUp = true
            continuation.finish()
            return
        }
        continuation.yield(samples)
    }

    /// The tracker took this many samples.
    func took(_ n: Int) {
        lock.lock()
        waiting -= n
        lock.unlock()
    }

    func giveUp() {
        lock.lock()
        stopped = true
        gaveUp = true
        lock.unlock()
        continuation.finish()
    }

    func finish() {
        lock.lock()
        stopped = true
        lock.unlock()
        continuation.finish()
    }
}
