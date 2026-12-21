import OverhearCore
import SwiftUI

public struct LiveWindow: View {
    @ObservedObject var controller: MeetingController
    @State private var follow = true

    public init(controller: MeetingController) { self.controller = controller }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let message = controller.problem ?? controller.error {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.orange.opacity(0.14)))
                    }
                    // Finished lines and the text still being spoken, together in time order,
                    // grouped into turns.
                    ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                        TurnView(turn: turn, tint: tint(for: turn.speaker))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
            .overlay {
                if turns.isEmpty {
                    if controller.isRecording {
                        ContentUnavailableView("Listening…", systemImage: "waveform",
                                               description: Text("Text appears here as people speak."))
                            .symbolEffect(.variableColor.iterative)
                    } else {
                        ContentUnavailableView("Not recording", systemImage: "waveform.slash",
                                               description: Text("A meeting's transcript shows here while it's recorded."))
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if !follow, !turns.isEmpty {
                    Button {
                        follow = true
                        withAnimation { proxy.scrollTo("end") }
                    } label: {
                        Label("Latest", systemImage: "arrow.down")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.quaternary))
                            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: follow)
            .onChange(of: controller.lines.count) { if follow { withAnimation { proxy.scrollTo("end") } } }
            .onChange(of: controller.pending) { if follow { proxy.scrollTo("end") } }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { status }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 6) {
                    Text("Auto-scroll").font(.callout).foregroundStyle(.secondary)
                    Toggle("Auto-scroll", isOn: $follow)
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                .padding(.horizontal, 6)
                .help("Keep the newest line in view")
            }
        }
        .frame(minWidth: 460, minHeight: 320)
    }

    @ViewBuilder private var status: some View {
        if case let .recording(since, _) = controller.state {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.red)
                    .symbolEffect(.pulse)
                Text(since, style: .timer).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
        }
    }

    private var turns: [Turn] {
        let done = controller.lines.map { Line(start: $0.start, speaker: $0.speaker, text: $0.text, pending: false) }
        let live = controller.pending.map {
            Line(start: $0.start, speaker: $0.track == .me ? controller.settings.myName : "Others",
                 text: $0.text, pending: true)
        }
        let ordered = (done + live).enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
        var out: [Turn] = []
        for l in ordered {
            if let last = out.last, last.speaker == l.speaker {
                out[out.count - 1].lines.append(l)
            } else {
                out.append(Turn(speaker: l.speaker, start: l.start, lines: [l]))
            }
        }
        return out
    }

    /// You in the accent colour; everyone else a steady colour of their own.
    private func tint(for speaker: String) -> Color {
        if speaker == controller.settings.myName { return .accentColor }
        if speaker == "Others" { return .gray }
        let palette: [Color] = [.orange, .green, .purple, .pink, .teal, .indigo, .brown, .mint, .cyan]
        let n = speaker.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[n % palette.count]
    }
}

private struct Line {
    let start: Double
    let speaker: String
    let text: String
    let pending: Bool
}

private struct Turn {
    let speaker: String
    let start: Double
    var lines: [Line]
}

private struct TurnView: View {
    let turn: Turn
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(initials)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.gradient))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(turn.speaker).font(.headline).foregroundStyle(tint)
                    Text(clock(turn.start)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                }
                paragraph
                    .font(.body)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The turn's lines as one paragraph; text still being spoken is dimmed.
    private var paragraph: Text {
        turn.lines.enumerated().reduce(Text("")) { acc, item in
            let (i, l) = item
            let piece = Text((i == 0 ? "" : " ") + l.text).foregroundColor(l.pending ? .secondary : .primary)
            return acc + piece
        }
    }

    private var initials: String {
        let words = turn.speaker.split(separator: " ")
        if words.count >= 2, words[0] == "Speaker", let n = words.last { return String(n.prefix(2)) }
        let letters = words.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    private func clock(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}
