import AVFoundation
import OverhearAudio
import SwiftUI

public struct FirstRunView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @State private var systemAudioChecked = false

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welcome to overhear").font(.title2.bold())
            Text("""
            overhear transcribes your online meetings on this Mac. It records two things: your \
            microphone, and the sound your meeting app plays. Speech recognition runs locally; \
            audio and text stay on this Mac.
            """)
            Text("""
            Good to know: your microphone is transcribed even while you are muted in the meeting app. \
            Recording other people may need their consent where you live.
            """).foregroundStyle(.secondary)
            HStack {
                Button(micGranted ? "Microphone allowed ✓" : "Allow microphone") {
                    AVCaptureDevice.requestAccess(for: .audio) { ok in Task { @MainActor in micGranted = ok } }
                }.disabled(micGranted)
                Button(systemAudioChecked ? "System audio checked ✓" : "Allow system audio") {
                    Task.detached {
                        // Creating a tap makes macOS ask for permission.
                        let probe = ProcessTapSource(bundleIDs: [])
                        try? probe.start()
                        probe.stop()
                        await MainActor.run { systemAudioChecked = true }
                    }
                }.disabled(systemAudioChecked)
            }
            HStack {
                Spacer()
                Button("Done") {
                    try? SettingsStoreBridge.saveIfMissing(model)
                    dismissWindow(id: "welcome")
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}

/// Writes the settings file on first run, which also marks the first run as done.
enum SettingsStoreBridge {
    @MainActor static func saveIfMissing(_ model: AppModel) throws {
        if model.isFirstRun { model.settings = model.settings }
    }
}
