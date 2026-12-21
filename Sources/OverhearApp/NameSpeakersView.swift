import AVFoundation
import OverhearCore
import SwiftUI

/// Names the speakers of a recent meeting. The transcript is relabelled and the voices are
/// remembered, so later meetings use the names by themselves.
public struct NameSpeakersView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var finalPass: FinalPassQueue
    @StateObject private var player = ClipPlayer()
    @State private var meetings: [URL] = []
    @State private var selected: URL?
    @State private var rows: [Row] = []
    @State private var message: (text: String, ok: Bool)?
    @State private var attendees: [String] = []

    struct Row: Identifiable {
        let id: String            // the label in the transcript now
        let samples: [TranscriptLine]
        var name: String
    }

    public init(model: AppModel) {
        self.model = model
        finalPass = model.finalPass
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if meetings.isEmpty {
                Text("No meetings to name yet.").font(.headline)
                Text("After a meeting, once overhear has found who spoke when, you can name the voices here.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("Meeting", selection: $selected) {
                    ForEach(meetings, id: \.self) { Text(Self.title(of: $0)).tag(URL?.some($0)) }
                }
                Text("Type the names of the voices you recognise. overhear uses the name by itself when it hears that voice in a later meeting.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach($rows) { $row in rowView($row) }
                    }
                }
                HStack {
                    if let m = message {
                        Text(m.text).font(.caption).foregroundStyle(m.ok ? Color.secondary : Color.red)
                    }
                    Spacer()
                    Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(rows.isEmpty)
                }
            }
        }
        .padding(16)
        .frame(width: 480, height: 520, alignment: .topLeading)
        .onAppear(perform: reload)
        .onChange(of: selected) { loadRows() }
        // A pass finishing adds a meeting to the list; names being typed are left alone.
        .onChange(of: finalPass.current) { _, now in if now == nil { refreshMeetings() } }
        .onDisappear { player.stop() }
    }

    private func rowView(_ row: Binding<Row>) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(row.wrappedValue.id).font(.headline)
                    Spacer()
                    if let start = row.wrappedValue.samples.first?.start, let audio = othersAudio {
                        let playing = player.playing == row.wrappedValue.id
                        Button(playing ? "Stop" : "Listen", systemImage: playing ? "stop.fill" : "play.fill") {
                            playing ? player.stop() : player.play(audio, from: start, tag: row.wrappedValue.id)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                ForEach(Array(row.wrappedValue.samples.enumerated()), id: \.offset) { _, l in
                    Text("“\(l.text)”").italic().foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    TextField("Name", text: row.name).textFieldStyle(.roundedBorder).onSubmit(save)
                    let offered = suggestions(for: row.wrappedValue.id)
                    if !offered.isEmpty {
                        Menu {
                            ForEach(offered, id: \.self) { name in Button(name) { row.wrappedValue.name = name } }
                        } label: {
                            Image(systemName: "person.crop.circle.badge.plus")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Pick from the meeting's attendees and the voices overhear knows")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func refreshMeetings() {
        meetings = SpeakerNaming.meetings(outputFolder: model.settings.outputFolder)
        if selected == nil, let first = meetings.first { selected = first }   // onChange loads its rows
    }

    private func reload() {
        meetings = SpeakerNaming.meetings(outputFolder: model.settings.outputFolder)
        if selected == nil || !meetings.contains(selected!) { selected = meetings.first }
        loadRows()
    }

    private func loadRows() {
        player.stop()
        message = nil
        guard let url = selected else { rows = []; return }
        let lines = MeetingFile.lines(of: url)
        attendees = MeetingFile.start(of: url).map(CalendarTitle.attendees(at:)) ?? []
        rows = SpeakerNaming.labels(transcript: url).map {
            Row(id: $0, samples: SpeakerNaming.samples(for: $0, in: lines), name: SpeakerNaming.isPlaceholder($0) ? "" : $0)
        }
    }

    private func save() {
        guard let url = selected else { return }
        do {
            try model.nameSpeakers(in: url, names: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.name) }))
            loadRows()
            message = ("Saved.", true)
        } catch let e as SpeakerNaming.InvalidName {
            message = e.name == model.settings.myName.trimmingCharacters(in: .whitespaces)
                ? ("“\(e.name)” is your own name, used for your microphone. Pick another name.", false)
                : ("“\(e.name)” can't be used: a name can't contain a colon or a line break.", false)
        } catch {
            message = ("Couldn't save: \(error.localizedDescription)", false)
        }
    }

    /// Names to offer for one voice: attendees, then known voices, minus names typed elsewhere.
    private func suggestions(for id: String) -> [String] {
        SpeakerNaming.suggestions(attendees: attendees, library: model.voiceLibrary.voices.map(\.name),
                                  myName: model.settings.myName,
                                  typed: rows.filter { $0.id != id }.map(\.name))
    }

    /// The others track of the selected meeting, if its audio is still kept.
    private var othersAudio: URL? {
        guard let url = selected else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        return ["m4a", "caf"].map { model.settings.audioFolder.appendingPathComponent("\(stem)-others.\($0)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// "Weekly sync — 2026-12-19 13:34", from the file's title and name.
    static func title(of url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let title = MeetingFile.field("title", of: url)
            .flatMap { try? JSONDecoder().decode(String.self, from: Data($0.utf8)) } ?? stem
        let parts = stem.split(separator: "-")
        guard parts.count >= 4, parts[3].count == 4 else { return title }
        return "\(title) — \(parts[0])-\(parts[1])-\(parts[2]) \(parts[3].prefix(2)):\(parts[3].suffix(2))"
    }
}

/// Plays a few seconds of a meeting's audio, one clip at a time.
@MainActor
final class ClipPlayer: ObservableObject {
    @Published private(set) var playing: String?
    private var player: AVAudioPlayer?
    private var timer: Task<Void, Never>?

    static let clipSeconds: Double = 8

    func play(_ url: URL, from start: TimeInterval, tag: String) {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.currentTime = max(0, start - 0.3)
        p.play()
        player = p
        playing = tag
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.clipSeconds * 1_000_000_000))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        player?.stop()
        player = nil
        playing = nil
    }
}
