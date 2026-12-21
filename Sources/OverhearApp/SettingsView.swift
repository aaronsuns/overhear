import AppKit
import OverhearAudio
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var appsText = ""
    @State private var forgetError: String?

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        Form {
            Section("Transcripts") {
                HStack {
                    Text(model.settings.outputFolder.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: chooseFolder)
                }
                Toggle("Tell speakers apart after the meeting", isOn: $model.settings.speakersAfterMeeting)
                Text("Transcribes the meeting again with a better model and labels the other voices by name if you have named them before, else Speaker 1, Speaker 2… Takes a minute or so after the meeting, on this Mac.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Toggle("Label speakers during the meeting", isOn: $model.settings.speakersLive)
                Text("The live transcript shows Speaker 1, Speaker 2… instead of Others, and the name of a voice you have named once it has heard enough of it. Up to four voices; the after-the-meeting pass corrects the rest.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Voices") {
                if model.voiceLibrary.voices.isEmpty {
                    Text("No named voices yet. To name the speakers of a meeting, choose Name speakers… in the menu.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.voiceLibrary.voices, id: \.name) { v in
                    HStack {
                        Text(v.name)
                        Text(v.samples.count == 1 ? "1 meeting" : "\(v.samples.count) meetings").foregroundStyle(.secondary)
                        Spacer()
                        Button("Forget") {
                            do { try model.forgetVoice(v.name) } catch { forgetError = error.localizedDescription }
                        }
                    }
                }
                if let e = forgetError { Text("Couldn't forget the voice: \(e)").font(.caption).foregroundStyle(.red) }
                Text("Voices are kept only on this Mac, as numbers that describe how each person sounds, not as audio.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Audio") {
                Picker("Keep each meeting's audio for", selection: $model.settings.keepAudioDays) {
                    Text("Don't keep").tag(0)
                    ForEach([7, 14, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) }
                }
                HStack {
                    Text(model.settings.audioFolder.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: chooseAudioFolder)
                }
                Text("Kept audio lets you transcribe a meeting again with a better model. About 30 MB an hour.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Automatic recording") {
                Toggle("Record meetings automatically", isOn: $model.settings.autoRecord)
                Toggle("Use the calendar event: title, attendees and full names", isOn: $model.settings.useCalendarTitles)
                    .onChange(of: model.settings.useCalendarTitles) { _, on in
                        guard on else { return }
                        Task {
                            if await !CalendarTitle.requestAccess() { model.settings.useCalendarTitles = false }
                        }
                    }
                Text("Starts when a meeting app turns on its microphone, stops 20 s after the call ends. Meetings not in your calendar are called \"Meeting\".")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Stop by itself") {
                Picker("When nobody has spoken for", selection: $model.settings.stopAfterQuietMinutes) {
                    ForEach([3, 5, 10, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                    Text("Never").tag(0)
                }
                Picker("When the recording reaches", selection: $model.settings.maxRecordingMinutes) {
                    ForEach([60, 120, 180, 240, 480], id: \.self) { Text("\($0 / 60) h").tag($0) }
                    Text("No limit").tag(0)
                }
                Text("Nobody speaking stops only recordings you started yourself; a meeting recorded automatically stops when its call ends.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("You") {
                TextField("Your name in transcripts", text: $model.settings.myName)
                Picker("Microphone", selection: $model.settings.micDeviceUID) {
                    Text("Same as the meeting app").tag(String?.none)
                    ForEach(MicSource.inputDevices(), id: \.uid) { d in Text(d.name).tag(String?.some(d.uid)) }
                }
                Text("By default overhear uses the microphone your meeting app uses. Headphones avoid echo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Meeting apps") {
                TextEditor(text: $appsText)
                    .font(.body.monospaced())
                    .frame(height: 70)
                    .onChange(of: appsText) {
                        model.settings.meetingAppBundleIDs = appsText.split(whereSeparator: \.isNewline)
                            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    }
                Text("One bundle ID per line. If none is running, overhear records all system audio.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        // Tall enough to show most settings at once; macOS keeps it within the screen.
        .frame(minHeight: 420, idealHeight: 1100)
        .onAppear { appsText = model.settings.meetingAppBundleIDs.joined(separator: "\n") }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = model.settings.outputFolder
        if p.runModal() == .OK, let u = p.url { model.settings.outputFolder = u }
    }

    private func chooseAudioFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = model.settings.audioFolder
        if p.runModal() == .OK, let u = p.url { model.settings.audioFolder = u }
    }
}
