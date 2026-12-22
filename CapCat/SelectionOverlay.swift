import SwiftUI
import Carbon.HIToolbox

enum SelectionPurpose {
    case screenshot
    case recording
    case text

    var accent: Color {
        switch self {
        case .screenshot: .accentColor
        case .recording: .red
        case .text: .green
        }
    }

    var symbol: String {
        switch self {
        case .screenshot: "viewfinder"
        case .recording: "record.circle"
        case .text: "text.viewfinder"
        }
    }

    func hint(windowSelection: Bool) -> String {
        let action = switch self {
        case .screenshot: L("ลากเพื่อกำหนดพื้นที่เอง", "Drag to select an area")
        case .recording: L("ลากเลือกพื้นที่ที่จะอัดวิดีโอ", "Drag the area to record")
        case .text: L("ลากคลุมข้อความที่ต้องการคัดลอก", "Drag over the text to copy")
        }
        let click = windowSelection ? L("คลิก = เลือกหน้าต่าง", "Click = window") : L("คลิก = ทั้งจอ", "Click = full screen")
        return L("\(action)     \(click)     ↩ ทั้งจอ     Esc ยกเลิก", "\(action),  \(click),  ↩ full screen,  Esc cancel")
    }
}

/// `rect` is in points relative to the screen's top-left corner; `nil` means the whole screen.
/// `windowID` is set when the user clicked a window instead of dragging.
struct SelectionResult {
    let screen: NSScreen
    let rect: CGRect?
    var windowID: CGWindowID?
}

/// A window that can be picked with one click, in its screen's top-left-origin coordinates.
struct OverlayWindow: Identifiable {
    let id: CGWindowID
    let rect: CGRect
    let appName: String
}

/// Lists on-screen app windows front-to-back so the topmost window under the mouse wins.
enum WindowLocator {
    struct WindowInfo {
        let id: CGWindowID
        /// Global Quartz coordinates (top-left of the primary display, y down).
        let frame: CGRect
        let appName: String
    }

    static func visibleWindows() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            // Layer 0 = regular app windows (skips the menu bar, Dock and other system UI).
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 40, frame.height >= 40,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  !PanelRegistry.excludedWindowIDs.contains(id) else { return nil }
            return WindowInfo(id: id, frame: frame, appName: info[kCGWindowOwnerName as String] as? String ?? "")
        }
    }

    /// The parts of `windows` visible on `screen`, converted to that screen's local coordinates.
    static func windows(_ windows: [WindowInfo], on screen: NSScreen) -> [OverlayWindow] {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let screenRect = CGRect(x: screen.frame.minX, y: primaryTop - screen.frame.maxY,
                                width: screen.frame.width, height: screen.frame.height)
        return windows.compactMap { window in
            let visible = window.frame.intersection(screenRect)
            guard !visible.isNull, visible.width >= 40, visible.height >= 40 else { return nil }
            return OverlayWindow(id: window.id,
                                 rect: visible.offsetBy(dx: -screenRect.minX, dy: -screenRect.minY),
                                 appName: window.appName)
        }
    }
}

/// Mouse position shared by every overlay so each screen can highlight the window under the cursor.
/// It's polled rather than tracked because the overlay panels never activate the app.
@Observable
final class OverlayPointer {
    var location = NSEvent.mouseLocation
}

/// Borderless panel that can take keyboard focus without activating the app,
/// so the app under test stays frontmost.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}


/// Covers every screen with a crosshair overlay and returns the area or window the user picks.
final class SelectionOverlayController {
    private static var current: SelectionOverlayController?

    private var panels: [NSPanel] = []
    private var keyMonitor: Any?
    private var pointerTask: Task<Void, Never>?
    private let pointer = OverlayPointer()
    private var continuation: CheckedContinuation<SelectionResult?, Never>?

    /// Pass `windows` (from `WindowLocator.visibleWindows()`, taken before anything is shown)
    /// to enable click-to-select-window; an empty array means drag-only selection.
    static func select(screens: [(screen: NSScreen, image: CGImage?)], windows: [WindowLocator.WindowInfo] = [],
                       purpose: SelectionPurpose) async -> SelectionResult? {
        current?.finish(nil)
        let controller = SelectionOverlayController()
        current = controller
        return await withCheckedContinuation { continuation in
            controller.continuation = continuation
            controller.present(screens, windows: windows, purpose: purpose)
        }
    }

    private func present(_ screens: [(screen: NSScreen, image: CGImage?)], windows: [WindowLocator.WindowInfo],
                         purpose: SelectionPurpose) {
        for entry in screens {
            let screen = entry.screen
            let panel = OverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = SelectionOverlayView(
                image: entry.image,
                purpose: purpose,
                pixelScale: screen.backingScaleFactor,
                screenFrame: screen.frame,
                windows: WindowLocator.windows(windows, on: screen),
                windowSelection: !windows.isEmpty,
                pointer: pointer
            ) { [weak self] rect, windowID in
                self?.finish(SelectionResult(screen: screen, rect: rect, windowID: windowID))
            }
            panel.contentView = FirstMouseHostingView(rootView: view)
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }

        let mouseScreen = NSScreen.underMouse
        let keyPanel = panels.first { $0.frame == mouseScreen.frame } ?? panels.first
        keyPanel?.makeKey()
        NSCursor.crosshair.push()

        pointerTask = Task { [pointer] in
            while !Task.isCancelled {
                let location = NSEvent.mouseLocation
                if location != pointer.location { pointer.location = location }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch Int(event.keyCode) {
            case kVK_Escape:
                self.finish(nil)
                return nil
            case kVK_Return, kVK_ANSI_KeypadEnter:
                self.finish(SelectionResult(screen: NSScreen.underMouse, rect: nil))
                return nil
            default:
                return event
            }
        }
    }

    private func finish(_ result: SelectionResult?) {
        guard let continuation else { return }
        self.continuation = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        pointerTask?.cancel()
        pointerTask = nil
        NSCursor.pop()
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        Self.current = nil
        continuation.resume(returning: result)
    }
}

private struct SelectionOverlayView: View {
    let image: CGImage?
    let purpose: SelectionPurpose
    let pixelScale: CGFloat
    let screenFrame: CGRect
    /// Front-to-back.
    let windows: [OverlayWindow]
    let windowSelection: Bool
    let pointer: OverlayPointer
    /// (area, windowID): area `nil` = whole screen.
    let onFinish: (CGRect?, CGWindowID?) -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?

    private var selection: CGRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    /// Mouse position in this screen's top-left coordinates, or nil when it's on another screen.
    private var hoverPoint: CGPoint? {
        let global = pointer.location
        guard NSMouseInRect(global, screenFrame, false) else { return nil }
        return CGPoint(x: global.x - screenFrame.minX, y: screenFrame.maxY - global.y)
    }

    /// The topmost window under the mouse, while the user isn't dragging.
    private var hoveredWindow: OverlayWindow? {
        guard windowSelection, selection == nil, let point = hoverPoint else { return nil }
        return windows.first { $0.rect.contains(point) }
    }

    var body: some View {
        let selection = selection
        let hoveredWindow = hoveredWindow
        let hoverPoint = hoverPoint

        ZStack(alignment: .topLeading) {
            if let image {
                // The frozen screenshot guarantees what you select is exactly what you get.
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }

            Canvas { context, size in
                let hole = selection ?? hoveredWindow?.rect
                var dim = Path(CGRect(origin: .zero, size: size))
                if let hole { dim.addRect(hole) }
                context.fill(dim, with: .color(.black.opacity(0.42)), style: FillStyle(eoFill: true))

                if let rect = selection {
                    context.stroke(Path(rect), with: .color(.white), lineWidth: 2)
                    context.stroke(Path(rect), with: .color(purpose.accent), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    for corner in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                                   CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)] {
                        let handle = CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: handle), with: .color(.white))
                        context.stroke(Path(ellipseIn: handle), with: .color(purpose.accent), lineWidth: 1.5)
                    }
                } else if let window = hoveredWindow {
                    let frame = Path(roundedRect: window.rect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 10)
                    context.fill(frame, with: .color(purpose.accent.opacity(0.12)))
                    context.stroke(frame, with: .color(purpose.accent), lineWidth: 3)
                } else if let point = hoverPoint {
                    var guides = Path()
                    guides.move(to: CGPoint(x: point.x, y: 0))
                    guides.addLine(to: CGPoint(x: point.x, y: size.height))
                    guides.move(to: CGPoint(x: 0, y: point.y))
                    guides.addLine(to: CGPoint(x: size.width, y: point.y))
                    context.stroke(guides, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
            }
            .allowsHitTesting(false)

            if let rect = selection, rect.width > 4, rect.height > 4 {
                sizeLabel("\(Int(rect.width * pixelScale)) × \(Int(rect.height * pixelScale))")
                    .position(x: rect.midX, y: max(rect.minY - 16, 14))
            } else if let window = hoveredWindow {
                sizeLabel("\(window.appName)  (\(Int(window.rect.width * pixelScale)) × \(Int(window.rect.height * pixelScale)))",
                          symbol: "macwindow")
                    .position(x: window.rect.midX, y: window.rect.minY > 30 ? window.rect.minY - 16 : window.rect.minY + 20)
            }

            if selection == nil {
                Label(purpose.hint(windowSelection: windowSelection), systemImage: purpose.symbol)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassPanel(in: .capsule)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 48)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.001))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStart == nil { dragStart = value.startLocation }
                    dragCurrent = value.location
                }
                .onEnded { value in
                    let rect = self.selection
                    dragStart = nil
                    dragCurrent = nil
                    if let rect, rect.width >= 5, rect.height >= 5 {
                        onFinish(rect, nil)
                    } else if windowSelection, let window = windows.first(where: { $0.rect.contains(value.location) }) {
                        // A click (no drag) on a window selects that window.
                        onFinish(window.rect, window.id)
                    } else {
                        onFinish(nil, nil)
                    }
                }
        )
        .ignoresSafeArea()
    }

    private func sizeLabel(_ text: String, symbol: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.black.opacity(0.72), in: Capsule())
        .allowsHitTesting(false)
    }
}
