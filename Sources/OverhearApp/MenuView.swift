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
            if let e = controller.error {
                Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button("Show live transcript") { open("live") }
            Button("Name speakers…") { open("speakers") }
            Button("Open transcripts folder") { model.openOutputFolder() }
            Button("Settings…") { open("settings") }
            Divider()
            Button("Quit overhear") {
                Task {
                    await controller.stop()
                    NSApp.terminate(nil)
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 280)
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
