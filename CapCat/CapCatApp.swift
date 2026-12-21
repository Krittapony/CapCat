import SwiftUI

@main struct CapCatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("CapCat", id: "main") {
            ContentView()
                .frame(minWidth: 900, minHeight: 600)
                // Rebuild every string when the language changes.
                .id(AppSettings.shared.language)
                .tint(Brand.primary)
        }
        .defaultSize(width: 1180, height: 760)

        MenuBarExtra {
            MenuBarPanel()
                .id(AppSettings.shared.language)
                .tint(Brand.primary)
        } label: {
            if AppModel.shared.recorder.isRecording {
                Image(systemName: "record.circle.fill")
            } else {
                Image("MenuBarIcon")
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .id(AppSettings.shared.language)
                .tint(Brand.primary)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Info.plist starts CapCat as a menu bar app (no Dock flash); show the icon only if enabled.
        if AppSettings.shared.showDockIcon {
            NSApp.setActivationPolicy(.regular)
        }
        AppSettings.shared.applyAppearance()
        AppModel.shared.bootstrap()
        _ = UpdateController.shared
        _ = SystemMonitor.shared
    }

    /// Keep running in the menu bar so global shortcuts keep working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
