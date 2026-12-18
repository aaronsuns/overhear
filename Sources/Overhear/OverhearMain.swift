import AppKit
import OverhearApp
import SwiftUI

@main
struct OverhearMain: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            MenuBarLabel(model: model, controller: model.controller)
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
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: controller.isRecording ? "record.circle.fill" : "waveform")
            .task {
                if model.isFirstRun {
                    openWindow(id: "welcome")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
    }
}
