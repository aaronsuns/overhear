import AppKit
import OverhearAudio
import SwiftUI

/// Settings in the style of System Settings: a sidebar of pages, each a short grouped form.
public struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var page: Page = .general

    public init(model: AppModel) { self.model = model }

    enum Page: String, CaseIterable, Identifiable {
        case general = "General", recording = "Recording", speakers = "Speakers", audio = "Audio", about = "About"
        var id: Self { self }
        var icon: String {
            switch self {
            case .general: "gearshape.fill"
            case .recording: "record.circle.fill"
            case .speakers: "person.2.fill"
            case .audio: "waveform"
            case .about: "info.circle.fill"
            }
        }
        var tint: Color {
            switch self {
            case .general: .gray
            case .recording: .red
            case .speakers: .blue
            case .audio: .orange
            case .about: .teal
            }
        }
    }

    public var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { p in
                Label { Text(p.rawValue) } icon: { IconTile(symbol: p.icon, tint: p.tint) }
                    .padding(.vertical, 2)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page {
                case .general: GeneralPage(model: model)
                case .recording: RecordingPage(model: model)
                case .speakers: SpeakersPage(model: model)
                case .audio: AudioPage(model: model)
                case .about: AboutPage()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(page.rawValue)
        }
        .frame(minWidth: 680, idealWidth: 720, minHeight: 460, idealHeight: 560)
    }
}

/// A white symbol on a coloured rounded square, as in System Settings' sidebar.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(tint.gradient))
    }
}

/// A folder as Finder shows it, with buttons to change it and to open it.
private struct FolderRow: View {
    let title: String
    let url: URL
    let choose: (URL) -> Void

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 18, height: 18)
                Text(shortPath).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(url.path)
                Button("Choose…", action: pick).controlSize(.small)
                Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(.borderless).help("Open in Finder")
            }
        }
    }

    private var shortPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }

    private func pick() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = url
        if p.runModal() == .OK, let u = p.url { choose(u) }
    }
}

private struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                TextField("Your name in transcripts", text: $model.settings.myName)
                Picker("Microphone", selection: $model.settings.micDeviceUID) {
                    Text("Same as the meeting app").tag(String?.none)
                    ForEach(MicSource.inputDevices(), id: \.uid) { d in Text(d.name).tag(String?.some(d.uid)) }
                }
            } header: { Text("You") } footer: {
                Footnote("By default overhear uses the microphone your meeting app uses. Headphones avoid echo.")
            }
            Section {
                FolderRow(title: "Save transcripts in", url: model.settings.outputFolder) { model.settings.outputFolder = $0 }
            } header: { Text("Transcripts") } footer: {
                Footnote("Each meeting is a Markdown file named after its date, time and title.")
            }
            Section {
                Link(destination: SupportLinks.zexa) { Label("Support on zexa.se", systemImage: "heart.fill") }
                Link(destination: SupportLinks.kofi) { Label("Support on Ko-fi", systemImage: "cup.and.saucer.fill") }
            } header: { Text("Support overhear") } footer: {
                Footnote("overhear is free. Donations help pay for an Apple Developer account, so it can be signed and notarised.")
            }
        }
    }
}

enum SupportLinks {
    static let zexa = URL(string: "https://zexa.se/support?ref=app")!
    static let kofi = URL(string: "https://ko-fi.com/aaronsuns")!
    static let repo = URL(string: "https://github.com/aaronsuns/overhear")!
    static let site = URL(string: "https://overhear.zexa.se")!
}

private struct RecordingPage: View {
    @ObservedObject var model: AppModel
    @State private var appsText = ""

    var body: some View {
        Form {
            Section {
                Toggle("Record meetings automatically", isOn: $model.settings.autoRecord)
                Toggle("Use the calendar event: title, attendees and full names", isOn: $model.settings.useCalendarTitles)
                    .onChange(of: model.settings.useCalendarTitles) { _, on in
                        guard on else { return }
                        Task {
                            if await !CalendarTitle.requestAccess() { model.settings.useCalendarTitles = false }
                        }
                    }
            } header: { Text("Automatic recording") } footer: {
                Footnote("Starts when a meeting app turns on its microphone, stops 20 s after the call ends. Meetings not in your calendar are called \"Meeting\".")
            }
            Section {
                Picker("When nobody has spoken for", selection: $model.settings.stopAfterQuietMinutes) {
                    ForEach([1, 2, 3, 5, 10, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                    Text("Never").tag(0)
                }
                Picker("When the recording reaches", selection: $model.settings.maxRecordingMinutes) {
                    ForEach([60, 120, 180, 240, 480], id: \.self) { Text("\($0 / 60) h").tag($0) }
                    Text("No limit").tag(0)
                }
            } header: { Text("Stop by itself") } footer: {
                Footnote("Nobody speaking stops only recordings you started yourself; a meeting recorded automatically stops when its call ends.")
            }
            Section {
                TextEditor(text: $appsText)
                    .font(.callout.monospaced())
                    .scrollContentBackground(.hidden)
                    .frame(height: 64)
                    .onChange(of: appsText) {
                        model.settings.meetingAppBundleIDs = appsText.split(whereSeparator: \.isNewline)
                            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    }
            } header: { Text("Meeting apps") } footer: {
                Footnote("One bundle ID per line. If none is running, overhear records all system audio.")
            }
        }
        .onAppear { appsText = model.settings.meetingAppBundleIDs.joined(separator: "\n") }
    }
}

private struct SpeakersPage: View {
    @ObservedObject var model: AppModel
    @State private var forgetError: String?
    @State private var forgetting: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.settings.speakersLive) {
                    Text("Label speakers during the meeting")
                    Text("Names voices you've named once it has heard enough of them; up to four at a time.")
                }
                Toggle(isOn: $model.settings.speakersAfterMeeting) {
                    Text("Tell speakers apart after the meeting")
                    Text("Transcribes again with a better model and names the voices; takes a minute or so.")
                }
            } header: { Text("Speakers") } footer: {
                Footnote("Without names, others are Speaker 1, Speaker 2… Everything runs on this Mac.")
            }
            Section {
                if model.voiceLibrary.voices.isEmpty {
                    Text("No named voices yet. To name the speakers of a meeting, choose Name speakers… in the menu.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.voiceLibrary.voices, id: \.name) { v in
                    HStack(spacing: 10) {
                        SpeakerBadge(name: v.name, tint: SpeakerStyle.tint(
                            for: v.name, myName: model.settings.myName,
                            order: model.voiceLibrary.voices.map(\.name)), size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.name)
                            Text(v.samples.count == 1 ? "Learned from 1 meeting" : "Learned from \(v.samples.count) meetings")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { forgetting = v.name } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Forget \(v.name)'s voice")
                    }
                }
                if let e = forgetError { Text("Couldn't forget the voice: \(e)").font(.caption).foregroundStyle(.red) }
            } header: { Text("Voices") } footer: {
                Footnote("Kept only on this Mac, as numbers that describe how each person sounds, not as audio.")
            }
        }
        .confirmationDialog("Forget \(forgetting ?? "")'s voice?", isPresented: Binding(
            get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })
        ) {
            Button("Forget", role: .destructive) {
                if let name = forgetting {
                    do { try model.forgetVoice(name) } catch { forgetError = error.localizedDescription }
                }
                forgetting = nil
            }
        } message: {
            Text("Later meetings will show them as Speaker 1, Speaker 2… until you name them again.")
        }
    }
}

private struct AudioPage: View {
    @ObservedObject var model: AppModel
    @State private var custom = false
    private static let presets = [7, 14, 30, 90, 365]
    private static let customTag = -1

    /// The picker shows "Custom…" when the saved number isn't one of the presets, or when it was just chosen.
    private var choice: Binding<Int> {
        Binding(
            get: {
                let d = model.settings.keepAudioDays
                return custom || (d != 0 && !Self.presets.contains(d)) ? Self.customTag : d
            },
            set: { v in
                custom = v == Self.customTag
                if !custom { model.settings.keepAudioDays = v }
            })
    }

    var body: some View {
        Form {
            Section {
                Picker("Keep each meeting's audio for", selection: choice) {
                    Text("Don't keep").tag(0)
                    ForEach(Self.presets, id: \.self) { Text("\($0) days").tag($0) }
                    Text("Custom…").tag(Self.customTag)
                }
                if choice.wrappedValue == Self.customTag {
                    LabeledContent("Number of days") {
                        HStack(spacing: 6) {
                            TextField("Days", value: $model.settings.keepAudioDays, format: .number)
                                .multilineTextAlignment(.trailing).frame(width: 70)
                            Stepper("", value: $model.settings.keepAudioDays, in: 1...3650).labelsHidden()
                        }
                    }
                    .onChange(of: model.settings.keepAudioDays) { _, d in
                        if d < 1 { model.settings.keepAudioDays = 1 } else if d > 3650 { model.settings.keepAudioDays = 3650 }
                    }
                }
                FolderRow(title: "Save audio in", url: model.settings.audioFolder) { model.settings.audioFolder = $0 }
            } header: { Text("Meeting audio") } footer: {
                Footnote("Kept audio lets you transcribe a meeting again with a better model. About 30 MB an hour.")
            }
        }
    }
}

private struct AboutPage: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("overhear").font(.title2.weight(.semibold))
                        Text("Version \(AppModel.version)").foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent("Licence", value: "PolyForm Shield 1.0.0")
                Link("Source code and releases", destination: SupportLinks.repo)
                Link("Website", destination: SupportLinks.site)
            } footer: {
                Footnote("Free to use, including at work; not to sell or to build a competing product from. Everything runs on this Mac.")
            }
            Section {
                Link(destination: SupportLinks.zexa) { Label("Support on zexa.se", systemImage: "heart.fill") }
                Link(destination: SupportLinks.kofi) { Label("Support on Ko-fi", systemImage: "cup.and.saucer.fill") }
            } header: { Text("Support overhear") } footer: {
                Footnote("Donations help pay for an Apple Developer account, so overhear can be signed and notarised.")
            }
        }
    }
}
