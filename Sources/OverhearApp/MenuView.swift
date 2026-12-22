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
        VStack(alignment: .leading, spacing: 12) {
            header
            switch controller.state {
            case .idle:
                TextField("Meeting title (optional)", text: $title)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6)))
                    .onSubmit(start)
                Button(action: start) {
                    Label("Start recording", systemImage: "record.circle")
                }
                .buttonStyle(ProminentStyle(tint: .accentColor))
                .keyboardShortcut(.defaultAction)
            case .recording:
                HStack(spacing: 8) {
                    Button { Task { await controller.stop() } } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(ProminentStyle(tint: .red))
                    if controller.startedBy == .auto {
                        Button { Task { await model.autoRecorder.skipCurrentMeeting() } } label: {
                            Label("Don't keep", systemImage: "trash")
                        }
                        .buttonStyle(ProminentStyle(tint: .secondary))
                    }
                }
            case .starting, .stopping:
                if let p = model.modelProgress { ProgressView(value: p).progressViewStyle(.linear) }
            }
            notices
            Divider().padding(.horizontal, -4)
            VStack(spacing: 2) {
                Button { open("live") } label: { MenuRowLabel("Live transcript", icon: "text.bubble") }
                Button { open("speakers") } label: { MenuRowLabel("Name speakers…", icon: "person.2") }
                Button { model.openOutputFolder() } label: { MenuRowLabel("Transcripts folder", icon: "folder") }
                Button { open("settings") } label: { MenuRowLabel("Settings…", icon: "gearshape") }
                Button { NSWorkspace.shared.open(SupportLinks.zexa) } label: { MenuRowLabel("Support overhear", icon: "heart") }
            }
            .buttonStyle(MenuRowStyle())
            Divider().padding(.horizontal, -4)
            Button {
                Task {
                    await controller.stop()
                    NSApp.terminate(nil)
                }
            } label: {
                HStack {
                    MenuRowLabel("Quit overhear", icon: "power")
                    Spacer()
                    Text("v\(AppModel.version)").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(MenuRowStyle())
        }
        .padding(12)
        .frame(width: 300)
        .onAppear { model.microphoneDenied = Permissions.microphoneDenied }
    }

    /// What overhear is doing, with an icon that says it at a glance.
    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(statusTint.opacity(0.18))
                Image(systemName: statusIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .symbolEffect(.pulse, isActive: controller.isRecording)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(statusTitle).font(.headline)
                    if case let .recording(since, _) = controller.state {
                        Text(since, style: .timer).font(.headline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if let s = statusDetail {
                    Text(s).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var notices: some View {
        if let f = finalPass.current {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Finding speakers in \(f.deletingPathExtension().lastPathComponent)…")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        if model.microphoneDenied {
            Notice(icon: "mic.slash.fill", tint: .orange,
                   text: "Microphone access is off, so your voice isn't transcribed.",
                   action: ("Open Microphone settings", Permissions.openMicrophoneSettings))
        }
        if let p = controller.problem {
            Notice(icon: "exclamationmark.triangle.fill", tint: .orange, text: p, action: nil)
        }
        if let e = controller.error {
            Notice(icon: "xmark.octagon.fill", tint: .red, text: e, action: nil)
        }
    }

    private var statusTitle: String {
        switch controller.state {
        case .idle: "Not recording"
        case .starting: model.modelProgress != nil ? "Downloading the speech model…" : "Starting…"
        case .recording: "Recording"
        case .stopping: "Finishing the transcript…"
        }
    }

    private var statusDetail: String? {
        switch controller.state {
        case .idle:
            model.settings.autoRecord ? "Starts by itself when a meeting starts in \(model.meetingAppNames)." : nil
        case let .recording(_, fileURL): fileURL.deletingPathExtension().lastPathComponent
        case .starting, .stopping: nil
        }
    }

    private var statusIcon: String {
        switch controller.state {
        case .idle: "waveform"
        case .starting, .stopping: "hourglass"
        case .recording: "record.circle.fill"
        }
    }

    private var statusTint: Color { controller.isRecording ? .red : .accentColor }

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

/// A short message in the menu, tinted by how much it matters, with an optional fix.
private struct Notice: View {
    let icon: String
    let tint: Color
    let text: String
    let action: (String, () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            .font(.caption)
            if let (title, run) = action {
                Button(title, action: run).buttonStyle(.link).font(.caption)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.12)))
    }
}

/// An icon and a title, the content of a menu line.
struct MenuRowLabel: View {
    let title: String
    let icon: String
    init(_ title: String, icon: String) { self.title = title; self.icon = icon }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
        }
    }
}

/// A menu line: the whole width clicks, and it lights up softly under the pointer.
struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : hovering && enabled ? 0.09 : 0)))
                .contentShape(Rectangle())
                .padding(.horizontal, -4)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// A filled, rounded, full-width button for the menu's main action.
struct ProminentStyle: ButtonStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View { Filled(configuration: configuration, tint: tint) }

    private struct Filled: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .foregroundStyle(tint == .secondary ? Color.primary : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(
                    tint == .secondary ? Color.primary.opacity(hovering ? 0.16 : 0.1)
                        : tint.opacity(configuration.isPressed ? 0.75 : hovering ? 0.9 : 1)))
                .contentShape(RoundedRectangle(cornerRadius: 8))
                .onHover { hovering = $0 }
        }
    }
}
