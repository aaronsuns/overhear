import Foundation

/// Deletes kept meeting audio once it is older than the settings allow.
public enum AudioRetention {
    /// overhear's own names: `YYYY-MM-DD-HHMM-<slug>-(me|others).(m4a|caf)`. Anything else in
    /// the folder (the user may have picked one that holds other audio) is never touched.
    static func isOurs(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2}-\d{4}-[a-z0-9-]+-(me|others)\.(m4a|caf)$"#,
                   options: .regularExpression) != nil
    }

    /// Removes recordings in `folder` last written more than `keepDays` days ago and returns them.
    /// Files from the last day are always spared, so a recording in progress is never touched.
    @discardableResult
    public static func sweep(folder: URL, keepDays: Int, now: Date = Date()) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
        else { return [] }
        let cutoff = now - Double(max(keepDays, 1)) * 86_400
        var removed: [URL] = []
        for u in items where isOurs(u.lastPathComponent) {
            guard let date = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < cutoff
            else { continue }
            if (try? fm.removeItem(at: u)) != nil { removed.append(u) }
        }
        return removed.sorted { $0.path < $1.path }
    }
}
