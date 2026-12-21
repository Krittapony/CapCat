import SwiftUI
import QuickLookThumbnailing

/// Main window: a compact action sidebar on the left, the folder browser as the main area.
struct ContentView: View {
    private var model: AppModel { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        HStack(spacing: 0) {
            ActionSidebar()
                .frame(width: 292)
                .padding(.leading, 12)
                .padding(.bottom, 12)

            FileBrowserView()
        }
        .background(AmbientBackground())
        .toolbar {
            ToolbarItemGroup {
                Button { model.openSaveFolder() } label: {
                    Label(L("เปิดใน Finder", "Open in Finder"), systemImage: "folder")
                }
                .help(L("เปิดโฟลเดอร์ใน Finder", "Open folder in Finder"))
                SettingsLink {
                    Label(L("ตั้งค่า", "Settings"), systemImage: "gearshape")
                }
                .help(L("ตั้งค่า", "Settings"))
            }
        }
        .onAppear {
            FileBrowser.shared.reload()
            model.reloadRecents()
        }
    }
}

// MARK: - Action sidebar

private struct ActionSidebar: View {
    private var model: AppModel { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding([.horizontal, .top], 14)
                .padding(.bottom, 10)

            // Actions scroll when the window is short; header and status stay put.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HeroCaptureCard(combo: settings.hotKeys[.captureArea]) {
                        model.perform(.captureArea)
                    }

                    group(L("จับภาพ", "Capture")) {
                        ActionRow(action: .captureFullScreen)
                        ActionRow(action: .capturePreviousArea)
                        ActionRow(action: .captureText)
                        ActionRow(action: .stepRecorder)
                    }

                    group(L("วิดีโอ", "Video")) {
                        ActionRow(action: .recordArea)
                        ActionRow(action: .recordFullScreen)
                    }

                    InstantReplayPanel()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)

            Divider().opacity(0.5)

            SystemStatusView(compact: true)
                .padding(10)
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 10) {
            // Bundled logo (same artwork as the app icon), so it never shows a stale cached icon.
            Image("AppLogo")
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
            Text("CapCat")
                .font(.system(size: 20, weight: .bold, design: .rounded))
            Spacer()
            if model.recorder.isRecording {
                RecordingPill()
                    .transition(.scale.combined(with: .opacity))
            } else if model.replay.isBuffering {
                StatusPill(text: "Replay", symbol: "gobackward", tint: Brand.secondary)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.recorder.isRecording)
        .animation(.snappy, value: model.replay.isBuffering)
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title: title)
                .padding(.leading, 4)
            VStack(spacing: 2) {
                content()
            }
            .padding(4)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// The primary action, sized and colored to be found instantly.
private struct HeroCaptureCard: View {
    let combo: KeyCombo?
    let perform: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 12) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(HotKeyAction.captureArea.title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(HotKeyAction.captureArea.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    KeyCaps(combo: combo, style: .onAccent, size: 9.5)
                        .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .shadow(color: Brand.primary.opacity(isHovering ? 0.4 : 0.25), radius: isHovering ? 16 : 10, y: 6)
        .onHover { hovering in withAnimation(.snappy(duration: 0.2)) { isHovering = hovering } }
    }
}

private struct ActionRow: View {
    let action: HotKeyAction

    @State private var isHovering = false
    private var model: AppModel { .shared }
    private var settings: AppSettings { .shared }

    /// Recording / step rows turn into a stop button while running.
    private var isStop: Bool {
        (action.isRecording && model.recorder.isRecording) || (action == .stepRecorder && StepRecorder.shared.isActive)
    }
    private var tint: Color { action.isRecording ? Brand.recording : Brand.primary }

    private var stopTitle: String {
        action == .stepRecorder
            ? L("จบบันทึก (\(StepRecorder.shared.stepCount))", "Finish Steps (\(StepRecorder.shared.stepCount))")
            : L("หยุดอัด", "Stop Recording")
    }

    var body: some View {
        Button { model.perform(action) } label: {
            HStack(spacing: 10) {
                Image(systemName: isStop ? "stop.fill" : action.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isStop ? .white : tint)
                    .frame(width: 32, height: 32)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isStop ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.14)))
                    }
                    .symbolEffect(.pulse, isActive: isStop)

                Text(isStop ? stopTitle : action.shortTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 6)

                KeyCaps(combo: settings.hotKeys[action], size: 9.5)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.07 : 0))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .help(action.subtitle)
        .onHover { hovering in withAnimation(.snappy(duration: 0.15)) { isHovering = hovering } }
    }
}

// MARK: - Instant Replay

private struct InstantReplayPanel: View {
    @Bindable private var settings = AppSettings.shared
    private var model: AppModel { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "gobackward")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(model.replay.isBuffering ? .white : Brand.secondary)
                    .frame(width: 32, height: 32)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(model.replay.isBuffering ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Brand.secondary.opacity(0.14)))
                    }
                    .symbolEffect(.rotate, isActive: model.replay.isBuffering)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Instant Replay")
                        .font(.system(size: 13, weight: .semibold))
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Toggle("", isOn: $settings.instantReplayEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(!ReplayBuffer.isSupported)
            }

            HStack(spacing: 8) {
                ChipPicker(selection: $settings.replayDuration,
                           options: [(5, L("5 วิ", "5s")), (10, L("10 วิ", "10s")), (15, L("15 วิ", "15s"))])
                Spacer(minLength: 0)

                Button { model.perform(.saveReplay) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                        KeyCaps(combo: settings.hotKeys[.saveReplay], style: model.replay.isBuffering ? .onAccent : .regular, size: 8.5)
                    }
                    .foregroundStyle(model.replay.isBuffering ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background {
                        Capsule().fill(model.replay.isBuffering ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Color.primary.opacity(0.06)))
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(!model.replay.isBuffering)
                .help(L("เก็บคลิปย้อนหลัง", "Save replay clip"))
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(ReplayBuffer.isSupported ? 1 : 0.6)
    }

    private var statusText: String {
        if !ReplayBuffer.isSupported { return L("ต้องใช้ macOS 27", "Requires macOS 27") }
        return model.replay.isBuffering
            ? L("กำลังเก็บ \(settings.replayDuration) วินาทีล่าสุด", "Keeping the last \(settings.replayDuration)s")
            : L("ปิดอยู่", "Off")
    }
}

// MARK: - Status pills

private struct StatusPill: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .glassEffect(.regular.tint(tint.opacity(0.15)), in: .capsule)
    }
}

private struct RecordingPill: View {
    private var model: AppModel { .shared }

    var body: some View {
        Button {
            Task { await model.stopRecording() }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(Brand.recording)
                    .frame(width: 7, height: 7)
                    .symbolEffect(.pulse)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(elapsed(at: context.date))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                }
                Image(systemName: "stop.fill")
                    .font(.caption2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(Brand.recording.opacity(0.25)).interactive(), in: .capsule)
        .help(L("หยุดอัด", "Stop recording"))
    }

    private func elapsed(at date: Date) -> String {
        guard let start = model.recorder.startDate else { return "00:00" }
        let seconds = max(0, Int(date.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Shared

struct ThumbnailView: View {
    let url: URL

    @State private var image: NSImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary.opacity(0.6))
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(
                    fileAt: url,
                    size: CGSize(width: 400, height: 250),
                    scale: 2,
                    representationTypes: .thumbnail
                )
                let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
                withAnimation(.easeOut(duration: 0.2)) { image = thumbnail }
            }
    }
}

/// Subtle press-down feedback for custom buttons.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

#Preview {
    ContentView()
        .frame(width: 1180, height: 760)
}

#Preview("Minimum size") {
    ContentView()
        .frame(width: 900, height: 600)
}
