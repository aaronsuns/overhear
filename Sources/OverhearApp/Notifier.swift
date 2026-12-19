import Foundation
import UserNotifications

/// Tells the user a recording started by itself, with a "Don't record this one" button.
@MainActor
public final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let category = "overhear.autoStart"
    nonisolated static let skipAction = "overhear.skip"

    /// Called when the user picks "Don't record this one", with that recording's transcript file.
    public var onSkip: (@MainActor (URL) async -> Void)?
    private var asked = false

    public override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let skip = UNNotificationAction(identifier: Self.skipAction, title: "Don't record this one",
                                        options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [skip], intentIdentifiers: []),
        ])
    }

    public func recordingStarted(title: String, app: String, file: URL) {
        Task {
            let center = UNUserNotificationCenter.current()
            if !asked {
                asked = true
                _ = try? await center.requestAuthorization(options: [.alert])
            }
            let content = UNMutableNotificationContent()
            content.title = "Recording \(title)"
            content.body = "overhear is transcribing this \(app) meeting on your Mac."
            content.categoryIdentifier = Self.category
            content.userInfo = ["file": file.path]
            // One per recording, so each skip button acts on its own meeting.
            try? await center.add(UNNotificationRequest(identifier: file.path, content: content, trigger: nil))
        }
    }

    // Show it even though overhear is the active app (it is a menu-bar app).
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == Self.skipAction,
              let path = response.notification.request.content.userInfo["file"] as? String else { return }
        let file = URL(fileURLWithPath: path)
        await MainActor.run { [weak self] in
            guard let skip = self?.onSkip else { return }
            Task { await skip(file) }
        }
    }
}
