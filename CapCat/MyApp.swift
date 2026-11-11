import SwiftUI

@main struct MyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("TesterCap", id: "main") {
            ContentView()
                .frame(minWidth: 760, minHeight: 560)
        }
        .defaultSize(width: 1000, height: 720)

        MenuBarExtra {
            MenuBarContent()
        } label: {
            Image(systemName: AppModel.shared.recorder.isRecording ? "record.circle.fill" : "camera.viewfinder")
        }

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.bootstrap()
    }

    /// Keep running in the menu bar so global shortcuts keep working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

private struct MenuBarContent: View {
    @Environment(\.openWindow) private var openWindow

    private var model: AppModel { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        if model.recorder.isRecording {
            Button("หยุดอัดวิดีโอ", systemImage: "stop.circle.fill") {
                Task { await model.stopRecording() }
            }
            Divider()
        }

        ForEach(HotKeyAction.allCases) { action in
            Button(action.title, systemImage: action.symbol) {
                // Small delay so the menu is gone before the screen is captured.
                model.perform(action, delay: .milliseconds(200))
            }
            .keyboardShortcut(settings.hotKeys[action]?.keyboardShortcut)
        }

        Divider()

        Button("เปิดหน้าหลัก") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("เปิดโฟลเดอร์ที่บันทึก") { model.openSaveFolder() }
        SettingsLink { Text("ตั้งค่า…") }
            .keyboardShortcut(",", modifiers: .command)

        Divider()

        Button("ออกจาก TesterCap") { NSApp.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }
}
