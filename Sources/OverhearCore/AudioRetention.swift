import Foundation

/// Deletes kept meeting audio once it is older than the settings allow.
public enum AudioRetention {
    static let extensions: Set<String> = ["m4a", "caf"]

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
        for u in items where extensions.contains(u.pathExtension.lowercased()) {
            guard let date = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < cutoff
            else { continue }
            if (try? fm.removeItem(at: u)) != nil { removed.append(u) }
        }
        return removed.sorted { $0.path < $1.path }
    }
}
