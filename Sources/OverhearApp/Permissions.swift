import AVFoundation
import AppKit
import OverhearAudio
import UserNotifications

/// Asks for what overhear needs when it launches, one dialog after another, so macOS doesn't
/// interrupt the first meeting with them. Each ask shows a dialog only while undecided.
@MainActor
enum Permissions {
    static var microphoneDenied: Bool {
        let s = AVCaptureDevice.authorizationStatus(for: .audio)
        return s == .denied || s == .restricted
    }

    /// Returns false when the calendar was asked about and refused.
    static func askAtLaunch(notifications: Bool, calendar: Bool) async -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        // macOS has no call that tells whether system audio may be recorded; creating a tap asks
        // when it's undecided and is silent otherwise.
        await Task.detached(priority: .utility) {
            let probe = ProcessTapSource(bundleIDs: [])
            try? probe.start()
            probe.stop()
        }.value
        if notifications {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        }
        var calendarAllowed = true
        if calendar, CalendarTitle.accessUndecided { calendarAllowed = await CalendarTitle.requestAccess() }
        return calendarAllowed
    }

    static func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}
