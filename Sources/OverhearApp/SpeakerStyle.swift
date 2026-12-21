import SwiftUI

/// How a speaker looks wherever overhear shows one: you in the accent colour, everyone else a
/// colour of their own, given in the order they first appear, so no two share one (up to nine).
enum SpeakerStyle {
    static let palette: [Color] = [.orange, .green, .purple, .pink, .teal, .indigo, .brown, .yellow, .cyan]

    /// `order` is everyone but you in the order they first appear.
    static func tint(for speaker: String, myName: String, order: [String]) -> Color {
        if speaker == myName { return .accentColor }
        if speaker == "Others" { return .gray }
        let others = order.filter { $0 != myName && $0 != "Others" }
        guard let i = others.firstIndex(of: speaker) else { return .gray }
        return palette[i % palette.count]
    }

    /// "Anna Berg" → "AB", "Speaker 2" → "2".
    static func initials(_ speaker: String) -> String {
        let words = speaker.split(separator: " ")
        if words.count >= 2, words[0] == "Speaker", let n = words.last { return String(n.prefix(2)) }
        let letters = words.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

/// A round badge with a speaker's initials.
struct SpeakerBadge: View {
    let name: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        Text(SpeakerStyle.initials(name))
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(tint.gradient))
    }
}
