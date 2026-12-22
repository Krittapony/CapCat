import SwiftUI

/// The panel that drops down from the menu bar icon: the most-used actions, live status
/// and the latest captures, styled like the dashboard.
struct MenuBarPanel: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    private var model: AppModel { .shared }
    private var settings: AppSettings { .shared }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if model.recorder.isRecording {
                recordingBanner
            }

            heroButton
            stepRecorderButton

            section(L("จับภาพ", "Capture")) {
                LazyVGrid(columns: columns, spacing: 8) {
                    tile(.captureFullScreen, title: L("เต็มจอ", "Full Screen"))
                    tile(.capturePreviousArea, title: L("พื้นที่เดิม", "Last Area"))
                    tile(.captureText, title: L("ข้อความ", "Text"))
                }
            }

            section(L("วิดีโอ", "Video")) {
                LazyVGrid(columns: columns, spacing: 8) {
                    tile(.recordArea, title: model.recorder.isRecording ? L("หยุดอัด", "Stop") : L("เฉพาะส่วน", "Area"))
                    tile(.recordFullScreen, title: model.recorder.isRecording ? L("หยุดอัด", "Stop") : L("เต็มจอ", "Full Screen"))
                    if ReplayBuffer.isSupported {
                        tile(.saveReplay, title: model.replay.isBuffering ? L("เก็บย้อนหลัง", "Save Replay") : L("เปิด Replay", "Turn On Replay"))
                    }
                }
            }

            if !model.recents.isEmpty {
                recentStrip
            }

            SystemStatusView(compact: true)

            Divider().opacity(0.5)
            footer
        }
        .padding(16)
        .frame(width: 344)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image("AppLogo")
                .resizable()
                .frame(width: 34, height: 34)
            Text("CapCat")
                .font(.system(size: 17, weight: .bold, design: .rounded))

            if model.replay.isBuffering && !model.recorder.isRecording {
                Label("Replay", systemImage: "gobackward")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Brand.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Brand.secondary.opacity(0.14), in: Capsule())
            }

            Spacer()

            Button {
                dismiss()
                UpdateController.shared.checkForUpdates()
                NSApp.activate()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .help(L("ตรวจหาอัปเดต…", "Check for Updates…"))

            Button {
                dismiss()
                openSettings()
                NSApp.activate()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .help(L("ตั้งค่า", "Settings"))
        }
    }

    private var recordingBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.recorder.isPaused ? Brand.primary : Brand.recording)
                .frame(width: 9, height: 9)
                .symbolEffect(.pulse, isActive: !model.recorder.isPaused)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(model.recorder.isPaused
                     ? L("พักอยู่  \(elapsed(at: context.date))", "Paused  \(elapsed(at: context.date))")
                     : L("กำลังอัด  \(elapsed(at: context.date))", "Recording  \(elapsed(at: context.date))"))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
            }
            Spacer()
            Button {
                Task { await model.recorder.togglePause() }
            } label: {
                Image(systemName: model.recorder.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Brand.primary)
                    .frame(width: 30, height: 24)
                    .background(Brand.primary.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressableStyle())
            .help(model.recorder.isPaused ? L("อัดต่อ", "Resume") : L("พักอัด", "Pause"))
            Button {
                dismiss()
                Task { await model.stopRecording() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill")
                    Text(L("หยุด", "Stop"))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Brand.recording, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .padding(10)
        .background(Brand.recording.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Actions

    private var heroButton: some View {
        Button { run(.captureArea) } label: {
            HStack(spacing: 12) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(HotKeyAction.captureArea.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text(L("ลากเลือก หรือคลิกหน้าต่าง", "Drag an area or click a window"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer(minLength: 6)
                ActionShortcut(action: .captureArea, style: .onAccent, size: 10)
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(Brand.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.2)))
            .shadow(color: Brand.secondary.opacity(0.35), radius: 10, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    /// Full-width row: start/finish the step recorder.
    private var stepRecorderButton: some View {
        let recorder = StepRecorder.shared
        return Button { run(.stepRecorder) } label: {
            HStack(spacing: 10) {
                Image(systemName: recorder.isActive ? "stop.fill" : HotKeyAction.stepRecorder.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(recorder.isActive ? .white : Brand.primary)
                    .frame(width: 28, height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(recorder.isActive ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Brand.primary.opacity(0.14)))
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(recorder.isActive ? L("จบบันทึกขั้นตอน (\(recorder.stepCount))", "Finish Steps (\(recorder.stepCount))")
                                           : HotKeyAction.stepRecorder.title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(HotKeyAction.stepRecorder.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                ActionShortcut(action: .stepRecorder, size: 8.5)
            }
            .padding(9)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private func tile(_ action: HotKeyAction, title: String) -> some View {
        MenuTile(
            symbol: action.isRecording && model.recorder.isRecording ? "stop.fill" : action.symbol,
            title: title,
            tint: action.isRecording || (action == .saveReplay) ? (action == .saveReplay ? Brand.secondary : Brand.recording) : Brand.primary,
            shortcutAction: action
        ) {
            run(action)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
            content()
        }
    }

    // MARK: - Recents

    private var recentStrip: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("ล่าสุด", "Recent"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("ดูทั้งหมด", "See All")) { openMain() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.secondary)
            }
            .padding(.horizontal, 2)

            HStack(spacing: 8) {
                ForEach(model.recents.prefix(4)) { item in
                    Button {
                        dismiss()
                        model.open(item)
                    } label: {
                        ThumbnailView(url: item.url)
                            .aspectRatio(16 / 11, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.1))
                            }
                            .overlay(alignment: .bottomLeading) {
                                if item.isVideo {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 16, height: 16)
                                        .background(.black.opacity(0.55), in: Circle())
                                        .padding(4)
                                }
                            }
                    }
                    .buttonStyle(PressableStyle())
                    .help(item.name)
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 4) {
            footerButton("macwindow", L("หน้าหลัก", "Main Window")) { openMain() }
            footerButton("folder", L("โฟลเดอร์", "Folder")) {
                dismiss()
                model.openSaveFolder()
            }
            Spacer()
            footerButton("power", L("ออก", "Quit")) { NSApp.terminate(nil) }
        }
    }

    private func footerButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        FooterButton(symbol: symbol, title: title, action: action)
    }

    // MARK: - Helpers

    /// Closes the panel first so it never shows up in the capture.
    private func run(_ action: HotKeyAction) {
        dismiss()
        model.perform(action, delay: .milliseconds(250))
    }

    private func openMain() {
        dismiss()
        openWindow(id: "main")
        NSApp.activate()
    }

    private func elapsed(at date: Date) -> String {
        model.recorder.elapsedText(at: date)
    }
}

/// Compact action button with an icon, label and shortcut keycaps.
private struct MenuTile: View {
    let symbol: String
    let title: String
    let tint: Color
    let shortcutAction: HotKeyAction
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ActionShortcut(action: shortcutAction, size: 8.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.09 : 0.045))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovering ? 0.12 : 0.06))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering in withAnimation(.snappy(duration: 0.12)) { isHovering = hovering } }
    }
}

private struct FooterButton: View {
    let symbol: String
    let title: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovering ? .primary : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background {
                    Capsule().fill(Color.primary.opacity(isHovering ? 0.08 : 0))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in withAnimation(.snappy(duration: 0.12)) { isHovering = hovering } }
    }
}

#Preview {
    MenuBarPanel()
}
