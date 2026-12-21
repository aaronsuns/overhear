import SwiftUI

public struct MenuView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: MeetingController
    @ObservedObject var finalPass: FinalPassQueue
    @Environment(\.openWindow) private var openWindow
    @State private var title = ""

    public init(model: AppModel) {
        self.model = model
        controller = model.controller
        finalPass = model.finalPass
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch controller.state {
            case .idle:
                Text("Not recording").font(.headline)
                if model.settings.autoRecord {
                    Text("Recording starts by itself when a meeting starts in \(model.meetingAppNames).")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                TextField("Meeting title (optional)", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(start)
                Button("Start recording", action: start).keyboardShortcut(.defaultAction)
                    .buttonStyle(MenuRowStyle())
            case .starting:
                Text(model.modelProgress != nil ? "Downloading the speech model…" : "Starting…").font(.headline)
                if let p = model.modelProgress { ProgressView(value: p) }
            case let .recording(since, fileURL):
                HStack {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Text("Recording").font(.headline)
                    Text(since, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                }
                Text(fileURL.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack {
                    Button("Stop") { Task { await controller.stop() } }
                    if controller.startedBy == .auto {
                        Button("Don't keep this one") { Task { await model.autoRecorder.skipCurrentMeeting() } }
                    }
                }
            case .stopping:
                Text("Finishing the transcript…").font(.headline)
            }
            if let f = finalPass.current {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Finding speakers in \(f.deletingPathExtension().lastPathComponent)…")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let p = controller.problem {
                Label(p, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
            if model.microphoneDenied {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Microphone access is off, so your voice isn't transcribed.",
                          systemImage: "mic.slash.fill")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Button("Open Microphone settings") { Permissions.openMicrophoneSettings() }
                        .buttonStyle(MenuRowStyle())
                }
            }
            if let e = controller.error {
                Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Button("Show live transcript") { open("live") }
                Button("Name speakers…") { open("speakers") }
                Button("Open transcripts folder") { model.openOutputFolder() }
                Button("Settings…") { open("settings") }
            }
            .buttonStyle(MenuRowStyle())
            Divider()
            Button("Quit overhear") {
                Task {
                    await controller.stop()
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(MenuRowStyle())
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 280)
        .onAppear { model.microphoneDenied = Permissions.microphoneDenied }
    }

    private func start() {
        let t = title
        title = ""
        open("live")
        Task { await controller.start(title: t) }
    }

    private func open(_ id: String) {
        openWindow(id: id)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// A menu line: the whole width clicks, and it lights up under the pointer like a system menu.
struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let lit = enabled && (hovering || configuration.isPressed)
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(lit ? Color.white : (enabled ? Color.primary : Color.secondary))
                .background(RoundedRectangle(cornerRadius: 5).fill(lit ? Color.accentColor : .clear))
                .contentShape(Rectangle())
                .padding(.horizontal, -8)   // text lines up with the rest; the highlight reaches out
                .onHover { hovering = $0 }
        }
    }
}
