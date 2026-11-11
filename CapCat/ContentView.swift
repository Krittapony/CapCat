import SwiftUI
import QuickLookThumbnailing

/// Main dashboard: quick actions with their shortcuts, plus recent captures.
struct ContentView: View {
    private var model: AppModel { .shared }
    private var settings: AppSettings { .shared }

    private let actionColumns = [GridItem(.adaptive(minimum: 160), spacing: 14)]
    private let recentColumns = [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if model.recorder.isRecording { recordingBanner }
                InstantReplayCard()
                actions
                recentSection
            }
            .padding(28)
        }
        .background {
            LinearGradient(
                colors: [Color.blue.opacity(0.10), Color.purple.opacity(0.06), Color.clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .toolbar {
            ToolbarItemGroup {
                Button { model.openSaveFolder() } label: {
                    Label("เปิดโฟลเดอร์", systemImage: "folder")
                }
                .help("เปิดโฟลเดอร์ที่บันทึก")
                SettingsLink {
                    Label("ตั้งค่า", systemImage: "gearshape")
                }
                .help("ตั้งค่าและปุ่มลัด")
            }
        }
        .onAppear { model.reloadRecents() }
    }

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 60, height: 60)
            .shadow(color: .purple.opacity(0.35), radius: 10, y: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text("TesterCap")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("จับภาพหน้าจอและอัดวิดีโอ วาดวงจุดบั๊กแล้ว Copy ส่งได้ในไม่กี่วินาที")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var recordingBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "record.circle.fill")
                .foregroundStyle(.red)
                .symbolEffect(.pulse)
            Text("กำลังอัดวิดีโอ…")
                .font(.headline)
            Spacer()
            Button {
                Task { await model.stopRecording() }
            } label: {
                Label("หยุดอัด", systemImage: "stop.fill")
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
        }
        .padding(14)
        .glassEffect(.regular.tint(.red.opacity(0.15)), in: .rect(cornerRadius: 16))
    }

    private var actions: some View {
        GlassEffectContainer(spacing: 14) {
            LazyVGrid(columns: actionColumns, spacing: 14) {
                ForEach(HotKeyAction.allCases) { action in
                    ActionTile(
                        action: action,
                        combo: settings.hotKeys[action],
                        isStop: action.isRecording && model.recorder.isRecording
                    ) {
                        model.perform(action)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("ล่าสุด")
                    .font(.title2.bold())
                Text("\(model.recents.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                Spacer()
                Button("รีเฟรช", systemImage: "arrow.clockwise") { model.reloadRecents() }
                    .buttonStyle(.borderless)
            }

            if model.recents.isEmpty {
                ContentUnavailableView(
                    "ยังไม่มีภาพหรือวิดีโอ",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text("กด \(settings.hotKeys[.captureArea]?.displayString ?? "ปุ่มลัด") เพื่อจับภาพแรกของคุณ")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                LazyVGrid(columns: recentColumns, spacing: 16) {
                    ForEach(model.recents) { item in
                        RecentCard(item: item)
                    }
                }
            }
        }
    }
}

/// Toggle and status for the rolling "save the last N seconds" buffer.
private struct InstantReplayCard: View {
    @Bindable private var settings = AppSettings.shared
    private var model: AppModel { .shared }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color.orange.gradient)
                Image(systemName: "gobackward")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.rotate, isActive: model.replay.isBuffering)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Instant Replay")
                        .font(.headline)
                    if model.replay.isBuffering {
                        Label("กำลังเก็บย้อนหลัง", systemImage: "circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .labelStyle(.titleAndIcon)
                            .imageScale(.small)
                    }
                }
                Text(!ReplayBuffer.isSupported
                     ? "ต้องใช้ macOS 27 ขึ้นไป"
                     : model.replay.isBuffering
                     ? "เจอบั๊กแล้วกด \(settings.hotKeys[.saveReplay]?.displayString ?? "ปุ่มลัด") เพื่อบันทึก \(settings.replayDuration) วินาทีที่เพิ่งผ่านไป"
                     : "เปิดไว้เพื่อเก็บบั๊กที่เกิดขึ้นแบบไม่ทันตั้งตัว โดยไม่ต้องกดอัดก่อน")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("ความยาว", selection: $settings.replayDuration) {
                Text("5 วิ").tag(5)
                Text("10 วิ").tag(10)
                Text("15 วิ").tag(15)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if model.replay.isBuffering {
                Button {
                    model.perform(.saveReplay)
                } label: {
                    Label("เก็บคลิป", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
            }

            Toggle("", isOn: $settings.instantReplayEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!ReplayBuffer.isSupported)
        }
        .padding(14)
        .glassEffect(.regular.tint(model.replay.isBuffering ? .orange.opacity(0.12) : .clear), in: .rect(cornerRadius: 18))
    }
}

private struct ActionTile: View {
    let action: HotKeyAction
    let combo: KeyCombo?
    let isStop: Bool
    let perform: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: perform) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill((isStop ? Color.red : action.tint).gradient)
                    Image(systemName: isStop ? "stop.fill" : action.symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(isStop ? "หยุดอัดวิดีโอ" : action.title)
                        .font(.headline)
                    Text(action.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                ShortcutBadge(combo: combo)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 172, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        .scaleEffect(isHovering ? 1.02 : 1)
        .animation(.snappy(duration: 0.18), value: isHovering)
        .onHover { isHovering = $0 }
    }
}

struct ShortcutBadge: View {
    let combo: KeyCombo?

    var body: some View {
        Text(combo?.displayString ?? "ไม่ได้ตั้งปุ่มลัด")
            .font(.system(.caption, design: .rounded).weight(.semibold))
            .foregroundStyle(combo == nil ? .tertiary : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct RecentCard: View {
    let item: CaptureItem

    @State private var isHovering = false
    private var model: AppModel { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailView(url: item.url)
                .frame(height: 130)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topLeading) {
                    if item.isVideo {
                        Label("วิดีโอ", systemImage: "play.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.6), in: Capsule())
                            .padding(8)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isHovering {
                        HStack(spacing: 6) {
                            quickButton("doc.on.doc", help: "Copy") { model.copyItem(item) }
                            quickButton("folder", help: "แสดงใน Finder") { model.reveal(item) }
                        }
                        .padding(8)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .padding(10)
        .background(.background.opacity(isHovering ? 0.9 : 0.6), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator.opacity(0.5)))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { model.open(item) }
        .onHover { hovering in withAnimation(.snappy(duration: 0.15)) { isHovering = hovering } }
        .contextMenu {
            Button(item.isVideo ? "เปิดวิดีโอ" : "เปิดใน Editor", systemImage: "pencil.tip.crop.circle") { model.open(item) }
            Button("Copy", systemImage: "doc.on.doc") { model.copyItem(item) }
            Button("แสดงใน Finder", systemImage: "folder") { model.reveal(item) }
            Divider()
            Button("ย้ายไปถังขยะ", systemImage: "trash", role: .destructive) { model.trash(item) }
        }
    }

    private func quickButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(help)
    }
}

private struct ThumbnailView: View {
    let url: URL

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipped()
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: url,
                size: CGSize(width: 360, height: 240),
                scale: 2,
                representationTypes: .thumbnail
            )
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}

#Preview {
    ContentView()
        .frame(width: 980, height: 700)
}
