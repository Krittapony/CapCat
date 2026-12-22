import SwiftUI

/// "Step Recorder": while active, every mouse click in any app saves a numbered
/// screenshot into one folder, so testers can just keep testing.
@Observable
final class StepRecorder {
    static let shared = StepRecorder()

    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var stepCount = 0
    private(set) var folder: URL?

    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var lastClick = Date.distantPast
    /// Fixed area for the "area" scope: screen + rect in that screen's top-left points.
    @ObservationIgnored private var area: (screen: NSScreen, rect: CGRect?)?

    private var settings: AppSettings { .shared }

    private init() {}

    var folderName: String { folder?.lastPathComponent ?? "" }

    func toggle() async {
        if isActive { stop() } else { await start() }
    }

    func togglePause() {
        isPaused.toggle()
        Toast.show(isPaused ? L("พักการบันทึกขั้นตอน", "Step recording paused") : L("บันทึกขั้นตอนต่อ", "Step recording resumed"),
                   symbol: isPaused ? "pause.fill" : "play.fill", tint: Brand.primary)
    }

    // MARK: - Start / stop

    func start() async {
        guard !isActive else { return }
        let previousApp = NSWorkspace.shared.frontmostApplication
        guard let name = askFolderName() else { return }

        let root = AppModel.shared.rootFolder
        var url = root.appending(path: name, directoryHint: .isDirectory)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = root.appending(path: "\(name) (\(counter))", directoryHint: .isDirectory)
            counter += 1
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            Toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tint: .red)
            return
        }

        area = nil
        if settings.stepScope == .area {
            guard let result = await SelectionOverlayController.select(screens: NSScreen.screens.map { ($0, nil) },
                                                                       purpose: .screenshot) else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            area = (result.screen, result.rect)
        }

        folder = url
        stepCount = 0
        isPaused = false
        isActive = true
        lastClick = .distantPast
        // Global monitors see clicks in other apps (not CapCat's own windows) and need no extra permission.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleClick(at: NSEvent.mouseLocation) }
        }
        StepRecorderHUD.show(on: NSScreen.underMouse)
        previousApp?.activate()
        Toast.show(L("เริ่มบันทึกขั้นตอน คลิกเพื่อจับภาพ", "Step recording on. Click to capture"),
                   symbol: "cursorarrow.click.2", tint: Brand.primary)
    }

    func stop() {
        guard isActive else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isActive = false
        isPaused = false
        StepRecorderHUD.hide()

        guard let folder else { return }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))?
            .filter { $0 != ".DS_Store" } ?? []
        if stepCount == 0 && contents.isEmpty {
            // Only ever delete the folder if nothing ended up in it.
            try? FileManager.default.removeItem(at: folder)
            Toast.show(L("ไม่มีขั้นตอนที่บันทึก", "No steps were recorded"), symbol: "tray", tint: .orange)
        } else {
            Toast.show(L("บันทึก \(stepCount) ขั้นตอนใน \(folder.lastPathComponent)", "Saved \(stepCount) steps in \(folder.lastPathComponent)"),
                       symbol: "checkmark.circle.fill")
            FileBrowser.shared.open(folder)
            // Bring up the dashboard on that folder if it's open.
            if let main = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true }) {
                main.makeKeyAndOrderFront(nil)
                NSRunningApplication.current.activate(options: [])
            }
            // Straight into the report: fill in notes and export Word / Excel / PDF.
            let finished = folder
            Task {
                // Give the last capture a moment to land in steps.json.
                try? await Task.sleep(for: .milliseconds(900))
                StepExportWindow.show(for: finished)
            }
        }
        AppModel.shared.reloadRecents()
        self.folder = nil
    }

    private func askFolderName() -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let suggested = "Steps \(formatter.string(from: .now))"

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = suggested
        field.placeholderString = L("เช่น BUG-123", "e.g. BUG-123")
        let alert = NSAlert()
        alert.messageText = L("บันทึกขั้นตอน", "Step Recorder")
        alert.informativeText = L("ตั้งชื่อโฟลเดอร์ แล้วคลิกทดสอบได้เลย ทุกคลิกจะถูกจับภาพ",
                                  "Name the folder, then just test. Every click is captured.")
        alert.accessoryView = field
        alert.addButton(withTitle: L("เริ่ม", "Start"))
        alert.addButton(withTitle: L("ยกเลิก", "Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = FileNaming.sanitized(field.stringValue)
        return name.isEmpty ? suggested : name
    }

    // MARK: - Capturing

    private func handleClick(at cocoaPoint: CGPoint) {
        guard isActive, !isPaused, let folder else { return }
        // Rapid double-clicks count as one step.
        guard Date.now.timeIntervalSince(lastClick) > 0.5 else { return }
        lastClick = .now
        stepCount += 1
        let number = stepCount
        let timing = settings.stepTiming
        // Remember where the click went, for the exported report (steps.json).
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let place = StepLog.windowInfo(at: CGPoint(x: cocoaPoint.x, y: primaryTop - cocoaPoint.y))
        let meta = StepMeta(time: .now, app: place.app, window: place.window)

        Task {
            if timing == .onClick || timing == .both {
                await captureStep(number, at: cocoaPoint, into: folder, suffix: nil, marker: true, meta: meta)
            }
            if timing == .afterClick || timing == .both {
                try? await Task.sleep(for: .milliseconds(600))
                await captureStep(number, at: cocoaPoint, into: folder,
                                  suffix: timing == .both ? L("หลังกด", "after") : nil,
                                  marker: timing == .afterClick, meta: meta)
            }
            FileBrowser.shared.reload()
        }
    }

    private struct StepMeta {
        let time: Date
        let app: String?
        let window: String?
    }

    private func captureStep(_ number: Int, at cocoaPoint: CGPoint, into folder: URL, suffix: String?, marker: Bool, meta: StepMeta) async {
        guard let (image, scale, clickInImage) = await capture(at: cocoaPoint) else { return }
        var result = image
        if marker, settings.stepShowClicks, let clickInImage {
            result = Self.drawMarker(on: result, at: clickInImage, number: number, scale: scale)
        }
        result = await AppModel.shared.autoRedacted(result, scale: scale)

        let base = String(format: "Step %02d", number) + (suffix.map { " (\($0))" } ?? "")
        let url = folder.appending(path: "\(base).png")
        guard let data = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url, options: .atomic)
        StepLog.record(file: url.lastPathComponent, number: number, time: meta.time,
                       app: meta.app, window: meta.window, in: folder)
        CaptureSoundPlayer.play(.capture)
    }

    /// Captures according to the scope setting. Returns the image, its pixel scale and
    /// where the click landed inside it (top-left pixel coordinates), if inside.
    private func capture(at cocoaPoint: CGPoint) async -> (CGImage, CGFloat, CGPoint?)? {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let quartzPoint = CGPoint(x: cocoaPoint.x, y: primaryTop - cocoaPoint.y)

        switch settings.stepScope {
        case .window:
            if let window = WindowLocator.visibleWindows().first(where: { $0.frame.contains(quartzPoint) }),
               let (image, scale) = try? await ScreenCaptureService.captureWindow(id: window.id) {
                let local = CGPoint(x: (quartzPoint.x - window.frame.minX) * scale, y: (quartzPoint.y - window.frame.minY) * scale)
                return (image, scale, local)
            }
            // Clicked the desktop or a window that can't be captured: fall back to the screen.
            return await captureScreen(at: cocoaPoint)
        case .screen:
            return await captureScreen(at: cocoaPoint)
        case .area:
            guard let area else { return await captureScreen(at: cocoaPoint) }
            let screen = area.screen
            guard let image = try? await ScreenCaptureService.capture(screen: screen, rect: area.rect) else { return nil }
            let scale = screen.backingScaleFactor
            let inScreen = CGPoint(x: cocoaPoint.x - screen.frame.minX, y: screen.frame.maxY - cocoaPoint.y)
            let origin = area.rect?.origin ?? .zero
            let local = CGPoint(x: (inScreen.x - origin.x) * scale, y: (inScreen.y - origin.y) * scale)
            let inside = local.x >= 0 && local.y >= 0 && local.x <= CGFloat(image.width) && local.y <= CGFloat(image.height)
            return (image, scale, inside ? local : nil)
        }
    }

    private func captureScreen(at cocoaPoint: CGPoint) async -> (CGImage, CGFloat, CGPoint?)? {
        let screen = NSScreen.screens.first { NSMouseInRect(cocoaPoint, $0.frame, false) } ?? NSScreen.underMouse
        guard let image = try? await ScreenCaptureService.capture(screen: screen, rect: nil) else { return nil }
        let scale = screen.backingScaleFactor
        let local = CGPoint(x: (cocoaPoint.x - screen.frame.minX) * scale, y: (screen.frame.maxY - cocoaPoint.y) * scale)
        return (image, scale, local)
    }

    /// Orange ring at the click plus a numbered badge, so the order of steps is obvious.
    static func drawMarker(on image: CGImage, at point: CGPoint, number: Int, scale: CGFloat) -> CGImage {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Core Graphics is bottom-left origin.
        let center = CGPoint(x: point.x, y: CGFloat(height) - point.y)
        let orange = NSColor(red: 1, green: 0.478, blue: 0.102, alpha: 1)
        let ring = 20 * scale
        let ringRect = CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)
        context.setFillColor(orange.withAlphaComponent(0.22).cgColor)
        context.fillEllipse(in: ringRect)
        context.setStrokeColor(orange.cgColor)
        context.setLineWidth(3.5 * scale)
        context.strokeEllipse(in: ringRect)
        context.setFillColor(orange.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - 3 * scale, y: center.y - 3 * scale, width: 6 * scale, height: 6 * scale))

        // Badge to the upper right of the ring.
        let badgeRadius = 13 * scale
        let badgeCenter = CGPoint(x: center.x + ring * 0.85, y: center.y + ring * 0.85)
        let badgeRect = CGRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius,
                               width: badgeRadius * 2, height: badgeRadius * 2)
        context.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 4 * scale,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
        context.setFillColor(orange.cgColor)
        context.fillEllipse(in: badgeRect)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(2 * scale)
        context.strokeEllipse(in: badgeRect.insetBy(dx: scale, dy: scale))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let text = "\(number)" as NSString
        let font = NSFont.systemFont(ofSize: (number > 9 ? 11.5 : 14) * scale, weight: .heavy)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: badgeCenter.x - size.width / 2, y: badgeCenter.y - size.height / 2), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()

        return context.makeImage() ?? image
    }
}
