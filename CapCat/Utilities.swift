import AppKit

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
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .displayNotFound: "ไม่พบหน้าจอที่ต้องการจับภาพ"
        case .encodingFailed: "ไม่สามารถแปลงไฟล์ภาพได้"
        }
    }
}

/// Plays the familiar macOS screenshot sound, falling back to a system alert sound.
enum ShutterSound {
    private static let sound: NSSound? = {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Grab.aif"
        return NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: "Tink")
    }()

    static func play() {
        guard AppSettings.shared.playSound else { return }
        sound?.stop()
        sound?.play()
    }
}
