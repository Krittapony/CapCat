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

    var hint: String {
        switch self {
        case .screenshot: "ลากเพื่อเลือกพื้นที่  •  คลิก หรือ ↩ = ทั้งจอ  •  Esc ยกเลิก"
        case .recording: "ลากเลือกพื้นที่ที่จะอัดวิดีโอ  •  คลิก หรือ ↩ = ทั้งจอ  •  Esc ยกเลิก"
        case .text: "ลากคลุมข้อความที่ต้องการคัดลอก  •  คลิก หรือ ↩ = ทั้งจอ  •  Esc ยกเลิก"
        }
    }
}

/// `rect` is in points relative to the screen's top-left corner; `nil` means the whole screen.
struct SelectionResult {
    let screen: NSScreen
    let rect: CGRect?
}

/// Borderless panel that can take keyboard focus without activating the app,
/// so the app under test stays frontmost.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Covers every screen with a crosshair overlay and returns the area the user drags out.
final class SelectionOverlayController {
    private static var current: SelectionOverlayController?

    private var panels: [NSPanel] = []
    private var keyMonitor: Any?
    private var continuation: CheckedContinuation<SelectionResult?, Never>?

    static func select(screens: [(screen: NSScreen, image: CGImage?)], purpose: SelectionPurpose) async -> SelectionResult? {
        current?.finish(nil)
        let controller = SelectionOverlayController()
        current = controller
        return await withCheckedContinuation { continuation in
            controller.continuation = continuation
            controller.present(screens, purpose: purpose)
        }
    }

    private func present(_ screens: [(screen: NSScreen, image: CGImage?)], purpose: SelectionPurpose) {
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
                pixelScale: screen.backingScaleFactor
            ) { [weak self] rect in
                self?.finish(SelectionResult(screen: screen, rect: rect))
            }
            panel.contentView = NSHostingView(rootView: view)
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }

        let mouseScreen = NSScreen.underMouse
        let keyPanel = panels.first { $0.frame == mouseScreen.frame } ?? panels.first
        keyPanel?.makeKey()
        NSCursor.crosshair.push()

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
    let onFinish: (CGRect?) -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var hoverPoint: CGPoint?

    private var selection: CGRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
                // The frozen screenshot guarantees what you select is exactly what you get.
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }

            Canvas { context, size in
                var dim = Path(CGRect(origin: .zero, size: size))
                if let rect = selection { dim.addRect(rect) }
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
                Text("\(Int(rect.width * pixelScale)) × \(Int(rect.height * pixelScale))")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.72), in: Capsule())
                    .position(x: rect.midX, y: max(rect.minY - 16, 14))
                    .allowsHitTesting(false)
            }

            if selection == nil {
                Label(purpose.hint, systemImage: purpose.symbol)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect()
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
                .onEnded { _ in
                    let rect = selection
                    dragStart = nil
                    dragCurrent = nil
                    if let rect, rect.width >= 5, rect.height >= 5 {
                        onFinish(rect)
                    } else {
                        onFinish(nil)
                    }
                }
        )
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hoverPoint = point
            case .ended: hoverPoint = nil
            }
        }
        .ignoresSafeArea()
    }
}
