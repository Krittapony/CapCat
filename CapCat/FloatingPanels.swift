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

/// Accepts the very first click even though CapCat isn't the active app,
/// so buttons on floating panels work in one click.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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

    /// Shows a large confirmation card in the middle of the screen under the mouse.
    /// It's click-through and never appears in captures.
    static func show(_ message: String, symbol: String = "checkmark.circle.fill", tint: Color = .green) {
        hideTask?.cancel()
        let panel = panel ?? makeFloatingPanel(interactive: false)
        Self.panel = panel

        let hosting = NSHostingView(rootView: ToastView(message: message, symbol: symbol, tint: tint))
        let size = hosting.fittingSize
        panel.contentView = hosting

        let visible = NSScreen.underMouse.visibleFrame
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        PanelRegistry.register(panel)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }

        hideTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 0 }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}

private struct ToastView: View {
    let message: String
    let symbol: String
    let tint: Color

    @State private var appeared = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(tint.gradient, in: Circle())
                .shadow(color: tint.opacity(0.4), radius: 10, y: 4)
                .symbolEffect(.bounce, options: .nonRepeating, value: appeared)

            Text(message)
                .font(.system(size: 15, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(minWidth: 220)
        .popupCard(cornerRadius: 26, accent: tint)
        .scaleEffect(appeared ? 1 : 0.88)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: appeared)
        .onAppear { appeared = true }
        .padding(30)
    }
}

// MARK: - Recording HUD

/// Floating timer + stop button while recording, plus a dashed frame around the recorded area.
enum RecordingHUD {
    private static var hud: NSPanel?
    private static var border: NSPanel?

    /// `stopAction` is the action that started the recording; its shortcut pressed again stops.
    static func show(on screen: NSScreen, area: CGRect?, stopAction: HotKeyAction) {
        hide()

        let panel = makeFloatingPanel(interactive: true)
        let hosting = FirstMouseHostingView(rootView: RecordingHUDView(recorder: AppModel.shared.recorder, stopAction: stopAction) {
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
    let stopAction: HotKeyAction
    let onStop: () -> Void

    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            // Dot stops blinking and turns orange while paused.
            Circle()
                .fill(recorder.isPaused ? Brand.primary : .red)
                .frame(width: 10, height: 10)
                .opacity(pulse && !recorder.isPaused ? 0.3 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            // The panel is sized once when shown, so a hidden copy of the longest label reserves its width.
            ZStack(alignment: .leading) {
            Text(L("พัก 00:00", "Paused 00:00"))
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .fixedSize()
                .hidden()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(recorder.isPaused ? L("พัก \(recorder.elapsedText(at: context.date))", "Paused \(recorder.elapsedText(at: context.date))")
                                       : recorder.elapsedText(at: context.date))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .foregroundStyle(recorder.isPaused ? AnyShapeStyle(Brand.primary) : AnyShapeStyle(.primary))
                    .contentTransition(.numericText())
                    .fixedSize()
            }
            }

            Button {
                Task { await recorder.togglePause() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 14)
                    ActionShortcut(action: .pauseRecording, size: 9)
                }
                    .foregroundStyle(Brand.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Brand.primary.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(recorder.isPaused ? L("อัดต่อ", "Resume") : L("พักอัด", "Pause"))

            // Solid colors (not glass) so the HUD stays clearly visible over any content.
            Button(action: onStop) {
                HStack(spacing: 7) {
                    Image(systemName: "stop.fill")
                    Text(L("หยุด", "Stop"))
                        .lineLimit(1)
                        .fixedSize()
                    ActionShortcut(action: stopAction, style: .onAccent)
                }
                .fixedSize()
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.red, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(L("หยุดอัด", "Stop"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .popupCard(cornerRadius: 30, accent: .red)
        .padding(14)
    }

}

// MARK: - Step recorder HUD

/// Floating bar shown while the step recorder is on: step count, pause and stop.
enum StepRecorderHUD {
    private static var panel: NSPanel?

    static func show(on screen: NSScreen) {
        hide()
        let panel = makeFloatingPanel(interactive: true)
        let hosting = FirstMouseHostingView(rootView: StepRecorderHUDView())
        let size = hosting.fittingSize
        panel.contentView = hosting
        let visible = screen.visibleFrame
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 4,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        PanelRegistry.register(panel)
        self.panel = panel
    }

    static func hide() {
        guard let panel else { return }
        PanelRegistry.unregister(panel)
        panel.orderOut(nil)
        self.panel = nil
    }
}

private struct StepRecorderHUDView: View {
    private var recorder: StepRecorder { .shared }
    private var settings: AppSettings { .shared }

    @State private var pulse = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(recorder.isPaused ? Color.gray : Brand.primary)
                .frame(width: 10, height: 10)
                .opacity(pulse && !recorder.isPaused ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            VStack(alignment: .leading, spacing: 0) {
                Text(recorder.isPaused ? L("พักอยู่", "Paused") : L("บันทึกขั้นตอน", "Recording steps"))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(recorder.folderName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            // Fixed width keeps the panel size stable as the label changes.
            .frame(width: 150, alignment: .leading)

            Text("\(recorder.stepCount)")
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Brand.primary)
                .frame(minWidth: 30)
                .padding(.vertical, 3)
                .background(Brand.primary.opacity(0.12), in: Capsule())
                .contentTransition(.numericText())
                .animation(.snappy, value: recorder.stepCount)
                .help(L("จำนวนขั้นตอน", "Steps"))

            Button { recorder.togglePause() } label: {
                Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Brand.primary)
                    .frame(width: 30, height: 28)
                    .background(Brand.primary.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(recorder.isPaused ? L("บันทึกต่อ", "Resume") : L("พัก", "Pause"))

            Button { recorder.stop() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                    Text(L("จบ", "Done"))
                    ActionShortcut(action: .stepRecorder, style: .onAccent, size: 9)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Brand.gradient, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .popupCard(cornerRadius: 30)
        .padding(14)
    }
}

/// White card used by every floating popup (toast, recording and step bars) — matches the
/// orange-and-white theme and never turns black in dark mode.
private struct PopupCard: ViewModifier {
    var cornerRadius: CGFloat
    var accent: Color

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color(white: 0.12))
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(accent.opacity(0.25), lineWidth: 1)
                    }
                    .shadow(color: Color(red: 0.45, green: 0.2, blue: 0).opacity(0.16), radius: 18, y: 8)
                    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
            }
            .environment(\.colorScheme, .light)
    }
}

private extension View {
    func popupCard(cornerRadius: CGFloat, accent: Color = Brand.primary) -> some View {
        modifier(PopupCard(cornerRadius: cornerRadius, accent: accent))
    }
}
