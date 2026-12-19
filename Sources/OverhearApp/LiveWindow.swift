import OverhearCore
import SwiftUI

public struct LiveWindow: View {
    @ObservedObject var controller: MeetingController
    @State private var follow = true

    public init(controller: MeetingController) { self.controller = controller }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if let message = controller.problem ?? controller.error {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if controller.lines.isEmpty && controller.pending.isEmpty {
                        Text(controller.isRecording ? "Listening… text appears as people speak." : "Not recording.")
                            .foregroundStyle(.secondary)
                    }
                    // Finished lines and the text still being spoken, together in time order.
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        lineView(time: row.start, speaker: row.speaker, text: row.text, pending: row.pending)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding()
                .textSelection(.enabled)
            }
            .onChange(of: controller.lines.count) { if follow { proxy.scrollTo("end") } }
            .onChange(of: controller.pending) { if follow { proxy.scrollTo("end") } }
        }
        .toolbar {
            Toggle("Follow", isOn: $follow).toggleStyle(.checkbox)
        }
        .frame(minWidth: 420, minHeight: 300)
    }

    private var rows: [(start: Double, speaker: String, text: String, pending: Bool)] {
        let done = controller.lines.map { (start: $0.start, speaker: $0.speaker, text: $0.text, pending: false) }
        let live = controller.pending.map {
            (start: $0.start, speaker: $0.track == .me ? controller.settings.myName : "Others",
             text: $0.text, pending: true)
        }
        return (done + live).enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }

    private func lineView(time: Double, speaker: String, text: String, pending: Bool) -> some View {
        let t = Int(time)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            (Text(speaker).bold() + Text("  ") + Text(text))
                .foregroundStyle(pending ? .secondary : .primary)
        }
    }
}
