import AppKit
import OverhearApp
import SwiftUI

/// Any normal quit (the menu, a script, logout, shutdown) finishes the recording first,
/// so the transcript is never left unfinished.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.finalPass.prepareForQuit()
        // Also while a stop is already finishing the file: wait for it rather than cut it short.
        guard let controller = model?.controller, controller.isBusy else { return .terminateNow }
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
        Window("Name speakers", id: "speakers") {
            NameSpeakersView(model: model)
        }
        .windowResizability(.contentMinSize)
        Window("overhear Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: true))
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
        Image(systemName: controller.problem != nil || controller.error != nil ? "exclamationmark.triangle.fill"
              : controller.isRecording ? "record.circle.fill" : "waveform")
            .task {
                delegate.model = model
                if model.isFirstRun {
                    openWindow(id: "welcome")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
    }
}
