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
                    if controller.lines.isEmpty && controller.pending.isEmpty {
                        Text(controller.isRecording ? "Listening… text appears as people speak." : "Not recording.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(controller.lines.enumerated()), id: \.offset) { _, line in
                        lineView(time: line.start, speaker: line.speaker, text: line.text, pending: false)
                    }
                    ForEach(controller.pending, id: \.track) { seg in
                        lineView(time: seg.start,
                                 speaker: seg.track == .me ? controller.settings.myName : "Others",
                                 text: seg.text, pending: true)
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
