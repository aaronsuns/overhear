import Foundation

/// Decides when a recording should stop by itself, so a forgotten Stop
/// does not record all night. A limit of 0 turns that rule off.
public enum AutoStop {
    /// Why to stop now, or nil to keep recording.
    /// - elapsed: seconds since the recording started.
    /// - sinceSpeech: seconds since either track last produced any text.
    public static func reason(elapsed: TimeInterval, sinceSpeech: TimeInterval,
                              quietMinutes: Int, maxMinutes: Int) -> String? {
        if maxMinutes > 0, elapsed >= Double(maxMinutes) * 60 {
            return "reached the \(duration(maxMinutes)) limit"
        }
        if quietMinutes > 0, sinceSpeech >= Double(quietMinutes) * 60 {
            return "no speech for \(duration(quietMinutes))"
        }
        return nil
    }

    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        switch (h, m) {
        case (0, _): return "\(m) min"
        case (_, 0): return "\(h) h"
        default: return "\(h) h \(m) min"
        }
    }
}
