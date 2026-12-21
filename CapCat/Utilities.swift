import AppKit
import Carbon.HIToolbox

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The screen that currently contains the mouse pointer.
    static var underMouse: NSScreen {
        let location = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(location, $0.frame, false) } ?? main ?? screens[0]
    }

    /// Converts a rect in this screen's top-left-origin coordinates into global AppKit coordinates.
    func globalRect(fromTopLeft rect: CGRect) -> NSRect {
        NSRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Video encoders require even pixel dimensions.
func evenDimension(_ value: CGFloat) -> Int {
    let rounded = Int(value.rounded())
    return max(2, rounded - rounded % 2)
}

extension CGPoint {
    static func / (point: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(x: point.x / scale, y: point.y / scale)
    }
}

enum CaptureError: LocalizedError {
    case displayNotFound
    case windowNotFound
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .displayNotFound: L("ไม่พบหน้าจอที่ต้องการจับภาพ", "Couldn't find the screen to capture")
        case .windowNotFound: L("ไม่พบหน้าต่างที่เลือก", "The selected window is gone")
        case .encodingFailed: L("ไม่สามารถแปลงไฟล์ภาพได้", "Couldn't encode the image")
        }
    }
}

/// Shows CapCat's editor/player windows without dragging the dashboard in front of the
/// app the user is working in, and hands focus back to that app afterwards.
enum WindowFocus {
    static let transientIdentifier = NSUserInterfaceItemIdentifier("capcat.transient")

    /// Brings only `window` forward. Returns the app to return to when it closes,
    /// or nil if CapCat itself was already frontmost.
    static func present(_ window: NSWindow) -> NSRunningApplication? {
        let previous = NSWorkspace.shared.frontmostApplication
        window.identifier = transientIdentifier
        window.makeKeyAndOrderFront(nil)
        // Without .activateAllWindows only the key/main window (this one) comes forward.
        NSRunningApplication.current.activate(options: [])
        return previous?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : previous
    }

    /// Returns to `app` once no other editor/player window is still open.
    static func restore(_ app: NSRunningApplication?, closing window: NSWindow) {
        guard let app, !app.isTerminated else { return }
        let othersOpen = NSApp.windows.contains { $0 !== window && $0.isVisible && $0.identifier == transientIdentifier }
        guard !othersOpen else { return }
        app.activate(options: [])
    }
}

/// Handles the "close without saving" keys chosen in Settings for the editor and video player.
enum CloseKeyMonitor {
    /// - Parameters:
    ///   - isTyping: while true, keys go to the text field instead.
    ///   - selection: returns true if the key was used to clear/delete a selection instead of closing.
    static func install(for window: NSWindow,
                        isTyping: @escaping () -> Bool = { false },
                        onEscape selectionEscape: @escaping () -> Bool = { false },
                        onBackspace selectionDelete: @escaping () -> Bool = { false }) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window, !isTyping(),
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            let keys = AppSettings.shared.editorCloseKeys
            let characters = event.charactersIgnoringModifiers ?? ""

            switch Int(event.keyCode) {
            // ~ sits left of 1 on ANSI keyboards and left of Z / below Esc on ISO ones.
            case kVK_ANSI_Grave, kVK_ISO_Section:
                guard keys.contains(.tilde) else { return event }
                window.performClose(nil)
                return nil
            case kVK_Delete, kVK_ForwardDelete:
                if selectionDelete() { return nil }
                guard keys.contains(.backspace) else { return event }
                window.performClose(nil)
                return nil
            case kVK_Escape:
                if selectionEscape() { return nil }
                guard keys.contains(.escape) else { return event }
                window.performClose(nil)
                return nil
            default:
                if keys.contains(.tilde), characters == "`" || characters == "~" {
                    window.performClose(nil)
                    return nil
                }
                return event
            }
        }
    }
}

// MARK: - Language

/// Current UI language, readable from any context. Views refresh via `.id(settings.language)`.
enum Lang {
    nonisolated(unsafe) static var isEnglish = false
}

/// Picks the Thai or English text for the current language.
nonisolated func L(_ thai: String, _ english: String) -> String {
    Lang.isEnglish ? english : thai
}

// MARK: - File naming

/// Builds file names from the pattern in Settings.
/// Tokens: {type} Screenshot/Recording/Replay, {date} 2026-11-11, {time} 14.30.05,
/// {app} the app that was in front when capturing, {n} running number in the folder (001).
enum FileNaming {
    static let defaultPattern = "{type} {date} at {time}"

    static let presets: [String] = [
        "{type} {date} at {time}",
        "{app} {date} {time}",
        "{type}-{n}",
        "{date}_{time}_{app}"
    ]

    static let tokens: [(token: String, thai: String, english: String)] = [
        ("{type}", "ประเภท", "Type"),
        ("{date}", "วันที่", "Date"),
        ("{time}", "เวลา", "Time"),
        ("{app}", "แอปที่ใช้อยู่", "Front app"),
        ("{n}", "ลำดับ", "Number")
    ]

    static func baseName(pattern: String, type: String, app: String?, number: Int, date: Date = .now) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HH.mm.ss"
        let source = pattern.trimmingCharacters(in: .whitespaces).isEmpty ? defaultPattern : pattern
        let name = source
            .replacingOccurrences(of: "{type}", with: type)
            .replacingOccurrences(of: "{date}", with: day.string(from: date))
            .replacingOccurrences(of: "{time}", with: time.string(from: date))
            .replacingOccurrences(of: "{app}", with: app ?? "CapCat")
            .replacingOccurrences(of: "{n}", with: String(format: "%03d", number))
        return sanitized(name)
    }

    /// Removes characters macOS doesn't allow in file names. Leading dots are dropped so a name
    /// can never be "." / ".." (parent folder) or create a hidden file that disappears from the list.
    static func sanitized(_ name: String) -> String {
        var cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "CapCat" : cleaned
    }
}

import SwiftUI

/// Reports the NSWindow hosting a SwiftUI view.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(view.window) }
    }
}

// MARK: - Window close cleanup

/// Runs a window's cleanup exactly once when it closes, removes its key monitor once,
/// and stops observing. Closing a window twice (e.g. Save + auto-close) used to remove
/// the same event monitor twice, which over-released it and crashed the app.
final class WindowCloseHandler {
    private static var active: [ObjectIdentifier: WindowCloseHandler] = [:]

    private var token: NSObjectProtocol?
    private var keyMonitor: Any?
    private var cleanup: (() -> Void)?

    static func attach(to window: NSWindow, keyMonitor: Any?, cleanup: @escaping () -> Void) {
        let handler = WindowCloseHandler()
        handler.keyMonitor = keyMonitor
        handler.cleanup = cleanup
        handler.token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak handler] _ in
            MainActor.assumeIsolated { handler?.run() }
        }
        active[ObjectIdentifier(handler)] = handler
    }

    private func run() {
        guard let cleanup else { return }
        self.cleanup = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        cleanup()
        Self.active[ObjectIdentifier(self)] = nil
    }
}

// MARK: - Path comparison

extension URL {
    /// Path components after resolving "." and "..", ignoring any trailing slash.
    private var normalizedComponents: [String] {
        standardizedFileURL.pathComponents
    }

    /// True if this URL is `folder` itself or anywhere inside it. Compares whole path
    /// components, so "~/ScreenShot2" is *not* inside "~/ScreenShot".
    func isInside(_ folder: URL) -> Bool {
        let mine = normalizedComponents, theirs = folder.normalizedComponents
        return mine.count >= theirs.count && Array(mine.prefix(theirs.count)) == theirs
    }

    func isSameLocation(as other: URL) -> Bool {
        normalizedComponents == other.normalizedComponents
    }
}
