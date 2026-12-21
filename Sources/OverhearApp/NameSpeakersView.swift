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
    /// Per meeting, how many voices still carry a Speaker N label.
    @State private var unnamed: [URL: Int] = [:]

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
        NavigationSplitView {
            List(meetings, id: \.self, selection: $selected) { url in
                MeetingRow(url: url, unnamed: unnamed[url] ?? 0)
            }
            .overlay {
                if meetings.isEmpty {
                    ContentUnavailableView("No meetings yet", systemImage: "person.2.slash",
                                           description: Text("After a meeting, once overhear has found who spoke when, its voices show here."))
                }
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 250, ideal: 260, max: 340)
        } detail: {
            detail
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 480, idealHeight: 620)
        .onAppear(perform: reload)
        .onChange(of: selected) { loadRows() }
        // A pass finishing adds a meeting to the list; names being typed are left alone.
        .onChange(of: finalPass.current) { _, now in if now == nil { refreshMeetings() } }
        .onDisappear { player.stop() }
    }

    @ViewBuilder private var detail: some View {
        if let url = selected {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Type the names of the voices you recognise. overhear names that voice by itself in later meetings.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 4)
                        if rows.isEmpty {
                            Text("No other voices in this meeting.").foregroundStyle(.secondary)
                        }
                        let order = rows.map(\.id)
                        ForEach($rows) { $row in
                            VoiceCard(row: $row,
                                      tint: SpeakerStyle.tint(for: row.id, myName: model.settings.myName, order: order),
                                      offered: suggestions(for: row.id),
                                      playing: player.playing == row.id,
                                      canPlay: othersAudio != nil && row.samples.first != nil,
                                      play: { togglePlay(row) },
                                      submit: save)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                Divider()
                HStack(spacing: 10) {
                    if let m = message {
                        Label(m.text, systemImage: m.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(m.ok ? Color.green : Color.red)
                            .font(.callout)
                    }
                    Spacer()
                    Button(action: save) { Text("Save names").padding(.horizontal, 6) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .disabled(rows.isEmpty)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.bar)
            }
            .navigationTitle(Self.parts(of: url).title)
        } else {
            ContentUnavailableView("Pick a meeting", systemImage: "person.2",
                                   description: Text("Choose a meeting on the left to name its voices."))
        }
    }

    private func togglePlay(_ row: Row) {
        guard let start = row.samples.first?.start, let audio = othersAudio else { return }
        player.playing == row.id ? player.stop() : player.play(audio, from: start, tag: row.id)
    }

    private func countUnnamed() {
        unnamed = Dictionary(uniqueKeysWithValues: meetings.map { url in
            (url, SpeakerNaming.labels(transcript: url).filter(SpeakerNaming.isPlaceholder).count)
        })
    }

    private func refreshMeetings() {
        meetings = SpeakerNaming.meetings(outputFolder: model.settings.outputFolder)
        countUnnamed()
        if selected == nil, let first = meetings.first { selected = first }   // onChange loads its rows
    }

    private func reload() {
        meetings = SpeakerNaming.meetings(outputFolder: model.settings.outputFolder)
        countUnnamed()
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
            countUnnamed()
            message = ("Saved. Later meetings will use these names.", true)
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
        let p = parts(of: url)
        return p.when.map { "\(p.title) — \($0)" } ?? p.title
    }

    /// The meeting's title, and its date and time ("2026-12-19 13:34") from the file name.
    static func parts(of url: URL) -> (title: String, when: String?) {
        let stem = url.deletingPathExtension().lastPathComponent
        let title = MeetingFile.field("title", of: url)
            .flatMap { try? JSONDecoder().decode(String.self, from: Data($0.utf8)) } ?? stem
        let parts = stem.split(separator: "-")
        guard parts.count >= 4, parts[3].count == 4 else { return (title, nil) }
        return (title, "\(parts[0])-\(parts[1])-\(parts[2]) \(parts[3].prefix(2)):\(parts[3].suffix(2))")
    }
}

/// A meeting in the sidebar: its title, when it was, and how many voices are still unnamed.
private struct MeetingRow: View {
    let url: URL
    let unnamed: Int

    var body: some View {
        let p = NameSpeakersView.parts(of: url)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).lineLimit(1)
                if let when = p.when { Text(when).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            if unnamed > 0 {
                Text("\(unnamed)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor))
                    .help(unnamed == 1 ? "1 voice to name" : "\(unnamed) voices to name")
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                    .help("Every voice is named")
            }
        }
        .padding(.vertical, 3)
    }
}

/// One voice of the meeting: what it said, a button to hear it, and its name.
private struct VoiceCard: View {
    @Binding var row: NameSpeakersView.Row
    let tint: Color
    let offered: [String]
    let playing: Bool
    let canPlay: Bool
    let play: () -> Void
    let submit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SpeakerBadge(name: row.name.isEmpty ? row.id : row.name, tint: tint, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name.isEmpty ? row.id : row.name).font(.headline)
                    if !row.name.isEmpty, row.name != row.id {
                        Text("was \(row.id)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if canPlay {
                    Button(action: play) {
                        Image(systemName: playing ? "stop.fill" : "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(playing ? Color.red : tint))
                    }
                    .buttonStyle(.plain)
                    .help(playing ? "Stop" : "Listen to this voice")
                }
            }
            if !row.samples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(row.samples.enumerated()), id: \.offset) { _, l in
                        Text(l.text).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(tint.opacity(0.5)).frame(width: 3) }
            }
            TextField("Name", text: $row.name, prompt: Text("Who is this?"))
                .textFieldStyle(.plain)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
                .onSubmit(submit)
            let chips = offered.filter { $0 != row.name }
            if !chips.isEmpty {
                ChipFlow(spacing: 6) {
                    ForEach(chips, id: \.self) { name in
                        Button { row.name = name } label: {
                            Text(name).font(.caption)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .help("Name this voice \(name)")
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].items.append(i)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([i], size.width, size.height))
            }
        }
        return rows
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
