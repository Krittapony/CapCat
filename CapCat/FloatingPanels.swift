import SwiftUI

/// Window IDs of our own floating UI, excluded from every screenshot and recording.
enum PanelRegistry {
    static var excludedWindowIDs: Set<CGWindowID> = []

    static func register(_ panel: NSWindow) {
        excludedWindowIDs.insert(CGWindowID(panel.windowNumber))
    }

    static func unregister(_ panel: NSWindow) {
        excludedWindowIDs.remove(CGWindowID(panel.windowNumber))
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private func makeFloatingPanel(interactive: Bool) -> NSPanel {
    let panel = HUDPanel(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    panel.level = .statusBar
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = !interactive
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    return panel
}

// MARK: - Toast

/// Small confirmation bubble ("Copied", "Saved") shown at the top of the active screen.
enum Toast {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(_ message: String, symbol: String = "checkmark.circle.fill", tint: Color = .green) {
        hideTask?.cancel()
        let panel = panel ?? makeFloatingPanel(interactive: false)
        Self.panel = panel

        let hosting = NSHostingView(rootView: ToastView(message: message, symbol: symbol, tint: tint))
        let size = hosting.fittingSize
        panel.contentView = hosting

        let visible = NSScreen.underMouse.visibleFrame
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 8,
                              width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        PanelRegistry.register(panel)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }

        hideTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 0 }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}

private struct ToastView: View {
    let message: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .symbolEffect(.bounce, options: .nonRepeating)
            Text(message)
                .font(.callout.weight(.semibold))
                .lineLimit(2)
                .frame(maxWidth: 440, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .glassEffect()
        .padding(12)
    }
}

// MARK: - Recording HUD

/// Floating timer + stop button while recording, plus a dashed frame around the recorded area.
enum RecordingHUD {
    private static var hud: NSPanel?
    private static var border: NSPanel?

    static func show(on screen: NSScreen, area: CGRect?) {
        hide()

        let panel = makeFloatingPanel(interactive: true)
        let hosting = NSHostingView(rootView: RecordingHUDView(recorder: AppModel.shared.recorder) {
            Task { await AppModel.shared.stopRecording() }
        })
        let size = hosting.fittingSize
        panel.contentView = hosting
        let visible = screen.visibleFrame
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 4,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        PanelRegistry.register(panel)
        hud = panel

        if let area {
            let frame = screen.globalRect(fromTopLeft: area).insetBy(dx: -3, dy: -3)
            let borderPanel = makeFloatingPanel(interactive: false)
            borderPanel.contentView = NSHostingView(rootView:
                Rectangle()
                    .strokeBorder(Color.red, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            )
            borderPanel.setFrame(frame, display: true)
            borderPanel.orderFrontRegardless()
            PanelRegistry.register(borderPanel)
            border = borderPanel
        }
    }

    static func hide() {
        for panel in [hud, border].compactMap({ $0 }) {
            PanelRegistry.unregister(panel)
            panel.orderOut(nil)
        }
        hud = nil
        border = nil
    }
}

private struct RecordingHUDView: View {
    let recorder: ScreenRecorder
    let onStop: () -> Void

    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(.red)
                .frame(width: 10, height: 10)
                .opacity(pulse ? 0.3 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(elapsed(at: context.date))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .contentTransition(.numericText())
            }

            Button(action: onStop) {
                Label("หยุด", systemImage: "stop.fill")
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassEffect()
        .padding(10)
    }

    private func elapsed(at date: Date) -> String {
        guard let start = recorder.startDate else { return "00:00" }
        let seconds = max(0, Int(date.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
