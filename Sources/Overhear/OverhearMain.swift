import AppKit
import OverhearApp
import SwiftUI

/// Any normal quit (the menu, a script, logout, shutdown) finishes the recording first,
/// so the transcript is never left unfinished.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller = model?.controller, controller.isRecording else { return .terminateNow }
        Task {
            await controller.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct OverhearMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            MenuBarLabel(model: model, controller: model.controller, delegate: delegate)
        }
        .menuBarExtraStyle(.window)

        Window("Live transcript", id: "live") {
            LiveWindow(controller: model.controller)
        }
        Window("overhear Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        Window("Welcome", id: "welcome") {
            FirstRunView(model: model)
        }
        .windowResizability(.contentSize)
    }
}

struct MenuBarLabel: View {
    let model: AppModel
    @ObservedObject var controller: MeetingController
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: controller.isRecording ? "record.circle.fill" : "waveform")
            .task {
                delegate.model = model
                if model.isFirstRun {
                    openWindow(id: "welcome")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
    }
}
