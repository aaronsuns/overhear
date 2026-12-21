import AVFoundation
import OverhearAudio
import SwiftUI
import UserNotifications

public struct FirstRunView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var systemAudioChecked = false
    @State private var notifications: UNAuthorizationStatus = .notDetermined

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Color.accentColor.gradient))
                        .shadow(color: Color.accentColor.opacity(0.35), radius: 10, y: 4)
                    Text("Welcome to overhear").font(.largeTitle.weight(.bold))
                    Text("Transcripts of your online meetings, made on this Mac.")
                        .font(.title3).foregroundStyle(.secondary)
                }
                .padding(.top, 8)

                VStack(alignment: .leading, spacing: 12) {
                    Point(icon: "lock.shield", tint: .green, title: "Stays on this Mac",
                          text: "Speech recognition runs locally. Audio and text never leave your Mac.")
                    Point(icon: "person.2.wave.2", tint: .blue, title: "Knows who spoke",
                          text: "Your microphone and the meeting's sound are recorded apart; name a voice once and later meetings use it.")
                    Point(icon: "bolt.badge.clock", tint: .orange, title: "Starts by itself",
                          text: "Recording begins when a call starts in your meeting app and ends with it.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 8) {
                    Text("Allow access").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Access(icon: "mic.fill", tint: .red, title: "Microphone",
                           text: "To transcribe what you say.",
                           state: micState, allow: allowMic)
                    Access(icon: "speaker.wave.2.fill", tint: .purple, title: "System audio",
                           text: "To transcribe the other people in the call.",
                           state: systemAudioChecked ? .done("Checked") : .ask, allow: allowSystemAudio)
                    Access(icon: "bell.badge.fill", tint: .orange, title: "Notifications",
                           text: "To tell you a recording started, with a button to skip it.",
                           state: notificationState, allow: allowNotifications)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 20)

            Divider()
            HStack(alignment: .center, spacing: 16) {
                Text("Your microphone is transcribed even while you're muted in the meeting app. Recording others may need their consent where you live.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    try? SettingsStoreBridge.saveIfMissing(model)
                    dismissWindow(id: "welcome")
                } label: { Text("Get started").padding(.horizontal, 10) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(.bar)
        }
        .frame(width: 560)
        .task {
            notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }

    private var micState: Access.State {
        switch mic {
        case .authorized: .done("Allowed")
        case .denied, .restricted: .denied
        default: .ask
        }
    }

    private var notificationState: Access.State {
        switch notifications {
        case .authorized, .provisional, .ephemeral: .done("Allowed")
        case .denied: .denied
        default: .ask
        }
    }

    private func allowMic() {
        if mic == .denied || mic == .restricted { Permissions.openMicrophoneSettings(); return }
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in mic = AVCaptureDevice.authorizationStatus(for: .audio) }
        }
    }

    private func allowSystemAudio() {
        Task.detached {
            // Creating a tap makes macOS ask for permission.
            let probe = ProcessTapSource(bundleIDs: [])
            try? probe.start()
            probe.stop()
            await MainActor.run { systemAudioChecked = true }
        }
    }

    private func allowNotifications() {
        if notifications == .denied { Permissions.openNotificationSettings(); return }
        Task {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert])
            notifications = await center.notificationSettings().authorizationStatus
        }
    }
}

/// One thing overhear does, with an icon.
private struct Point: View {
    let icon: String
    let tint: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A permission overhear asks for, with a button that turns into its state.
private struct Access: View {
    enum State: Equatable { case ask, done(String), denied }

    let icon: String
    let tint: Color
    let title: String
    let text: String
    let state: State
    let allow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(tint.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch state {
            case .ask:
                Button("Allow", action: allow).buttonStyle(.bordered).controlSize(.regular)
            case let .done(label):
                Label(label, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).foregroundStyle(.green)
            case .denied:
                Button("Open Settings", action: allow).buttonStyle(.bordered).tint(.orange)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Writes the settings file on first run, which also marks the first run as done.
enum SettingsStoreBridge {
    @MainActor static func saveIfMissing(_ model: AppModel) throws {
        if model.isFirstRun { model.settings = model.settings }
    }
}
