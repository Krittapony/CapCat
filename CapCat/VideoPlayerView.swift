import SwiftUI
import AVKit

/// Opens recordings in an in-app player window with trimming.
enum VideoPlayerWindowManager {
    private static var windows: [NSWindow] = []
    private static var delegates: [ObjectIdentifier: VideoWindowDelegate] = [:]

    /// `isSaved: false` opens a fresh recording as a draft that must be saved with ⌘S.
    static func open(url: URL, isSaved: Bool = true) {
        // Reuse an existing window for the same file.
        if let existing = windows.first(where: { ($0.contentViewController as? NSHostingController<VideoPlayerScreen>)?.rootView.controller.url == url }) {
            _ = WindowFocus.present(existing)
            return
        }

        let controller = VideoPlayerController(url: url, isSaved: isSaved)
        let visible = (NSScreen.main ?? NSScreen.underMouse).visibleFrame
        let size = NSSize(width: min(1040, visible.width * 0.85), height: min(720, visible.height * 0.85))

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = url.deletingPathExtension().lastPathComponent
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // The player is always black, so its controls must be light even in the light theme.
        window.appearance = NSAppearance(named: .darkAqua)
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 700, height: 460)

        let hosting = NSHostingController(rootView: VideoPlayerScreen(controller: controller) { [weak window] in
            window?.performClose(nil)
        })
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()

        let delegate = VideoWindowDelegate(controller: controller)
        window.delegate = delegate
        delegates[ObjectIdentifier(window)] = delegate
        // While trimming, ⌫ / ~ / Esc belong to the trim bar, not to "close window".
        let keyMonitor = CloseKeyMonitor.install(for: window, isTyping: { controller.isTrimming || controller.isExporting })

        windows.append(window)
        let returnTo = WindowFocus.present(window)
        WindowCloseHandler.attach(to: window, keyMonitor: keyMonitor) { [weak window] in
            controller.player.pause()
            if let window {
                delegates[ObjectIdentifier(window)] = nil
                WindowFocus.restore(returnTo, closing: window)
            }
            windows.removeAll { $0 === window }
        }
        controller.player.play()
    }
}

/// Asks before closing a recording that hasn't been saved yet.
private final class VideoWindowDelegate: NSObject, NSWindowDelegate {
    let controller: VideoPlayerController
    private var allowClose = false

    init(controller: VideoPlayerController) {
        self.controller = controller
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if controller.isSaved || allowClose { return true }
        controller.player.pause()
        let alert = NSAlert()
        alert.messageText = L("บันทึกวิดีโอนี้ไหม?", "Save this video?")
        alert.informativeText = L("ถ้าไม่บันทึก วิดีโอนี้จะหายไป", "If you don't save, the video will be lost.")
        alert.addButton(withTitle: L("บันทึก", "Save"))
        alert.addButton(withTitle: L("ไม่บันทึก", "Don't Save"))
        alert.addButton(withTitle: L("ยกเลิก", "Cancel"))
        alert.beginSheetModal(for: sender) { [weak self, weak sender] response in
            guard let self, let sender else { return }
            switch response {
            case .alertFirstButtonReturn:
                if self.controller.save() { sender.close() }
            case .alertSecondButtonReturn:
                self.controller.discard()
                self.allowClose = true
                sender.close()
            default:
                break
            }
        }
        return false
    }
}

@Observable
final class VideoPlayerController {
    private(set) var url: URL
    let player: AVPlayer
    private(set) var isSaved: Bool
    private(set) var duration: Double = 0
    private(set) var fileSize: Int64 = 0
    private(set) var isExporting = false
    /// Text for the busy overlay (e.g. "Making GIF… 40%"); nil = the default "Saving…".
    private(set) var progressText: String?
    /// The QuickTime-style trim bar is showing.
    private(set) var isTrimming = false
    var isBusy: Bool { isTrimming || isExporting }

    @ObservationIgnored weak var playerView: AVPlayerView?

    init(url: URL, isSaved: Bool = true) {
        self.url = url
        self.isSaved = isSaved
        player = AVPlayer(url: url)
        Task { await loadInfo() }
    }

    var name: String { url.deletingPathExtension().lastPathComponent }

    var infoText: String {
        let seconds = Int(duration.rounded())
        let size = ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
        return String(format: "%d:%02d", seconds / 60, seconds % 60) + "  (" + size + ")"
    }

    private func loadInfo() async {
        let asset = AVURLAsset(url: url)
        duration = (try? await asset.load(.duration).seconds) ?? 0
        fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// Moves the draft into the save folder (⌘S).
    @discardableResult
    func save() -> Bool {
        guard !isSaved else { return true }
        let position = player.currentTime()
        guard let saved = AppModel.shared.saveVideo(from: url) else { return false }
        url = saved
        isSaved = true
        player.replaceCurrentItem(with: AVPlayerItem(url: saved))
        player.seek(to: position)
        Toast.show(L("บันทึกวิดีโอแล้ว", "Video saved"), symbol: "square.and.arrow.down.fill")
        return true
    }

    func discard() {
        guard !isSaved else { return }
        player.replaceCurrentItem(with: nil)
        try? FileManager.default.removeItem(at: url)
    }

    /// Shows the QuickTime-style trim bar, then exports the kept range to a new file.
    func trim() async {
        guard let playerView, playerView.canBeginTrimming else {
            Toast.show(L("วิดีโอยังโหลดไม่เสร็จ ลองใหม่อีกครั้ง", "The video is still loading. Try again"),
                       symbol: "hourglass", tint: .orange)
            return
        }
        player.pause()
        isTrimming = true
        let result = await playerView.beginTrimming()
        isTrimming = false
        guard result == .okButton, let item = player.currentItem else { return }

        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
        guard end > start else { return }

        isExporting = true
        defer { isExporting = false }
        // Passthrough can only cut on keyframes (black / frozen frames at the start);
        // re-encoding cuts exactly where the user trimmed.
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetHighestQuality) else { return }
        session.timeRange = CMTimeRange(start: start, end: end)
        let output = trimmedURL()
        do {
            try await session.export(to: output, as: .mov)
            let previous = url
            url = output
            player.replaceCurrentItem(with: AVPlayerItem(url: output))
            await loadInfo()
            if isSaved {
                AppModel.shared.registerSavedFile(output)
            } else {
                try? FileManager.default.removeItem(at: previous)
            }
            Toast.show(L("ตัดวิดีโอแล้ว", "Video trimmed"), symbol: "scissors", tint: .orange)
        } catch {
            Toast.show(L("ตัดวิดีโอไม่สำเร็จ", "Couldn't trim the video"), symbol: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    /// Grabs the current frame as a full-resolution still and opens it in the editor.
    func captureFrame() async {
        player.pause()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            let (image, _) = try await generator.image(at: player.currentTime())
            EditorWindowManager.open(image: image, scale: NSScreen.main?.backingScaleFactor ?? 2)
        } catch {
            Toast.show(L("จับภาพเฟรมไม่สำเร็จ", "Couldn't grab the frame"), symbol: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    /// Exports a GIF or resized MP4 next to the video (or into the save folder for an unsaved
    /// draft), then copies the new file so it can be pasted straight into Jira / Teams.
    func export(_ option: VideoExportOption) async {
        guard !isBusy else { return }
        player.pause()
        isExporting = true
        progressText = option.isGIF ? L("กำลังทำ GIF…", "Making GIF…") : L("กำลังทำ MP4…", "Making MP4…")
        defer {
            isExporting = false
            progressText = nil
        }
        let output = exportURL(for: option)
        do {
            try await VideoExporter.export(url, as: option, to: output) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, self.isExporting else { return }
                    self.progressText = L("กำลังทำ GIF… \(Int(fraction * 100))%", "Making GIF… \(Int(fraction * 100))%")
                }
            }
            AppModel.shared.registerSavedFile(output)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([output as NSURL])
            let size = ByteCountFormatter.string(fromByteCount: Int64((try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0),
                                                 countStyle: .file)
            Toast.show(L("Export \(option.fileExtension.uppercased()) แล้ว (\(size)) คัดลอกไว้แล้ว วางได้เลย",
                         "Exported \(option.fileExtension.uppercased()) (\(size)). Copied, ready to paste"),
                       symbol: "square.and.arrow.up.fill")
        } catch {
            try? FileManager.default.removeItem(at: output)
            Toast.show(L("Export ไม่สำเร็จ", "Export failed"), symbol: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func exportURL(for option: VideoExportOption) -> URL {
        let folder = isSaved ? url.deletingLastPathComponent() : AppModel.shared.rootFolder
        let base = "\(name) (\(option.fileTag))"
        var candidate = folder.appending(path: "\(base).\(option.fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = folder.appending(path: "\(base) \(counter).\(option.fileExtension)")
            counter += 1
        }
        return candidate
    }

    func copyFile() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        Toast.show(L("คัดลอกไฟล์วิดีโอแล้ว", "Video file copied"), symbol: "doc.on.clipboard.fill")
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func trimmedURL() -> URL {
        let folder = url.deletingLastPathComponent()
        let base = name.replacingOccurrences(of: " (ตัด)", with: "") + " (ตัด)"
        var candidate = folder.appending(path: "\(base).mov")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = folder.appending(path: "\(base) \(counter).mov")
            counter += 1
        }
        return candidate
    }
}

struct VideoPlayerScreen: View {
    let controller: VideoPlayerController
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(controller.name)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !controller.isSaved {
                            Text(L("ยังไม่ได้บันทึก", "Unsaved"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.orange.opacity(0.15), in: Capsule())
                        }
                    }
                    Text(controller.infoText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 84)

                Spacer()

                if controller.isSaved {
                    Button(action: controller.revealInFinder) {
                        Image(systemName: "folder")
                    }
                    .help(L("แสดงใน Finder", "Show in Finder"))
                }

                Button(action: onClose) {
                    ShortcutLabel(title: L("ปิด", "Close"), keys: AppSettings.shared.closeKeySymbols)
                }
                .disabled(controller.isBusy)

                Button(action: controller.copyFile) {
                    ShortcutLabel(title: "Copy", systemImage: "doc.on.doc", keys: ["⌘", "C"])
                }
                .glassButton()
                .keyboardShortcut("c", modifiers: .command)
                .disabled(controller.isBusy)

                Button { controller.save() } label: {
                    ShortcutLabel(title: controller.isSaved ? L("บันทึกแล้ว", "Saved") : "Save",
                                  systemImage: controller.isSaved ? "checkmark" : "square.and.arrow.down",
                                  keys: ["⌘", "S"], onAccent: !controller.isSaved)
                }
                .glassButton(prominent: true)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(controller.isSaved || controller.isBusy)
            }
            .controlSize(.large)
            .padding(.trailing, 14)
            .frame(height: 52)

            PlayerViewRepresentable(controller: controller)
                .overlay(alignment: .top) {
                    if controller.isTrimming {
                        Label(L("ลากขอบเหลืองที่แถบด้านล่างเพื่อเลือกช่วง แล้วกด Trim หรือ Cancel เพื่อยกเลิก",
                                "Drag the yellow handles below to choose the range, then click Trim, or Cancel to stop"),
                              systemImage: "scissors")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .padding(.top, 12)
                            .transition(.opacity)
                    }
                }
                .overlay {
                    if controller.isExporting {
                        ProgressView(controller.progressText ?? L("กำลังบันทึก…", "Saving…"))
                            .padding(20)
                            .glassPanel(in: .rect(cornerRadius: 16))
                    }
                }

            // Editing tools sit right under the timeline; the top bar is for the file itself.
            HStack(spacing: 10) {
                Button { Task { await controller.trim() } } label: {
                    ShortcutLabel(title: L("ตัดหัวท้ายวิดีโอ", "Trim Video"), systemImage: "scissors", keys: ["⌘", "T"])
                }
                .help(L("เลือกช่วงที่จะเก็บ แล้วตัดส่วนหัวและท้ายออก", "Choose the part to keep and cut the start and end"))
                .keyboardShortcut("t", modifiers: .command)
                .disabled(controller.isBusy)

                Button { Task { await controller.captureFrame() } } label: {
                    Label(L("จับภาพเฟรมนี้", "Grab Frame"), systemImage: "camera.viewfinder")
                }
                .help(L("เปิดเฟรมนี้ใน Editor", "Open this frame in the editor"))
                .disabled(controller.isBusy)

                Menu {
                    Section("GIF") {
                        ForEach(VideoExportOption.gifOptions) { option in
                            Button(option.title) { Task { await controller.export(option) } }
                        }
                    }
                    Section("MP4") {
                        ForEach(VideoExportOption.mp4Options) { option in
                            Button(option.title) { Task { await controller.export(option) } }
                        }
                    }
                } label: {
                    Label(L("แปลงเป็น GIF / MP4", "Convert to GIF / MP4"), systemImage: "square.and.arrow.up")
                }
                .fixedSize()
                .help(L("แปลงเป็น GIF หรือ MP4 ขนาดเล็กลง สำหรับแนบ Jira / Teams", "Convert to GIF or a smaller MP4 for Jira / Teams"))
                .disabled(controller.isBusy)
            }
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
        }
        .background(Color.black)
        .ignoresSafeArea(.container, edges: .top)
    }
}

private struct PlayerViewRepresentable: NSViewRepresentable {
    let controller: VideoPlayerController

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = controller.player
        view.controlsStyle = .floating
        view.showsFrameSteppingButtons = true
        view.showsSharingServiceButton = true
        controller.playerView = view
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== controller.player {
            view.player = controller.player
        }
    }
}
