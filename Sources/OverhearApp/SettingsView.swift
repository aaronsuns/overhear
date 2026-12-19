import AppKit
import OverhearAudio
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var appsText = ""

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        Form {
            Section("Transcripts") {
                HStack {
                    Text(model.settings.outputFolder.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: chooseFolder)
                }
                Toggle("Keep the audio recordings", isOn: $model.settings.keepAudio)
            }
            Section("Stop by itself") {
                Picker("When nobody has spoken for", selection: $model.settings.stopAfterQuietMinutes) {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                    Text("Never").tag(0)
                }
                Picker("When the recording reaches", selection: $model.settings.maxRecordingMinutes) {
                    ForEach([60, 120, 180, 240, 480], id: \.self) { Text("\($0 / 60) h").tag($0) }
                    Text("No limit").tag(0)
                }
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
}
