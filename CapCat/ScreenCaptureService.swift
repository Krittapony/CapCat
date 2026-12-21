import AppKit
import ScreenCaptureKit

/// A frozen image of one display, used as the backdrop while the user selects an area.
struct DisplaySnapshot {
    let screen: NSScreen
    let image: CGImage
}

/// Thin wrapper around ScreenCaptureKit for still screenshots.
enum ScreenCaptureService {
    static func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// Captures every connected display so area selection can work on any screen.
    static func snapshotAllDisplays() async throws -> [DisplaySnapshot] {
        let content = try await shareableContent()
        var snapshots: [DisplaySnapshot] = []
        for screen in NSScreen.screens {
            guard let display = display(for: screen, in: content) else { continue }
            let image = try await capture(display: display, screen: screen, rect: nil, content: content)
            snapshots.append(DisplaySnapshot(screen: screen, image: image))
        }
        return snapshots
    }

    /// Captures one display, optionally limited to `rect` (points, top-left origin of that display).
    static func capture(screen: NSScreen, rect: CGRect?) async throws -> CGImage {
        let content = try await shareableContent()
        guard let display = display(for: screen, in: content) else { throw CaptureError.displayNotFound }
        return try await capture(display: display, screen: screen, rect: rect, content: content)
    }

    /// Captures a single window by itself: no wallpaper or overlapping windows, even if it's partly covered.
    /// Returns the image and its pixels-per-point scale.
    static func captureWindow(id: CGWindowID) async throws -> (CGImage, CGFloat) {
        let content = try await shareableContent()
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            throw CaptureError.windowNotFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, scale)
    }

    static func display(for screen: NSScreen, in content: SCShareableContent) -> SCDisplay? {
        guard let id = screen.displayID else { return nil }
        return content.displays.first { $0.displayID == id }
    }

    /// Our own floating panels (toasts, recording HUD) are never part of a capture.
    static func excludedWindows(in content: SCShareableContent) -> [SCWindow] {
        content.windows.filter { PanelRegistry.excludedWindowIDs.contains($0.windowID) }
    }

    private static func capture(display: SCDisplay, screen: NSScreen, rect: CGRect?, content: SCShareableContent) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows(in: content))
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        let region = rect ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
        if let rect { config.sourceRect = rect }
        config.width = Int((region.width * scale).rounded())
        config.height = Int((region.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
