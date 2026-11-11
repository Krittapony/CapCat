import SwiftUI
import AVKit

/// Opens recordings in an in-app player window with trimming.
enum VideoPlayerWindowManager {
    private static var windows: [NSWindow] = []

    static func open(url: URL) {
        // Reuse an existing window for the same file.
        if let existing = windows.first(where: { ($0.contentViewController as? NSHostingController<VideoPlayerScreen>)?.rootView.controller.url == url }) {
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let controller = VideoPlayerController(url: url)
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
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 700, height: 460)

        let hosting = NSHostingController(rootView: VideoPlayerScreen(controller: controller))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()

        windows.append(window)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated {
                controller.player.pause()
                windows.removeAll { $0 === window }
            }
        }

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        controller.player.play()
    }
}

@Observable
final class VideoPlayerController {
    private(set) var url: URL
    let player: AVPlayer
    private(set) var duration: Double = 0
    private(set) var fileSize: Int64 = 0
    private(set) var isExporting = false

    @ObservationIgnored weak var playerView: AVPlayerView?

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        Task { await loadInfo() }
    }

    var name: String { url.deletingPathExtension().lastPathComponent }

    var infoText: String {
        let seconds = Int(duration.rounded())
        let size = ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
        return String(format: "%d:%02d", seconds / 60, seconds % 60) + "  •  " + size
    }

    private func loadInfo() async {
        let asset = AVURLAsset(url: url)
        duration = (try? await asset.load(.duration).seconds) ?? 0
        fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// Shows the QuickTime-style trim bar, then exports the kept range to a new file.
    func trim() async {
        guard let playerView, playerView.canBeginTrimming else { return }
        player.pause()
        let result = await playerView.beginTrimming()
        guard result == .okButton, let item = player.currentItem else { return }

        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
        guard end > start else { return }

        isExporting = true
        defer { isExporting = false }
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetPassthrough) else { return }
        session.timeRange = CMTimeRange(start: start, end: end)
        let output = trimmedURL()
        do {
            try await session.export(to: output, as: .mov)
            url = output
            player.replaceCurrentItem(with: AVPlayerItem(url: output))
            await loadInfo()
            AppModel.shared.registerSavedFile(output)
            Toast.show("ตัดวิดีโอแล้ว • บันทึกเป็นไฟล์ใหม่ (ต้นฉบับยังอยู่)", symbol: "scissors", tint: .orange)
        } catch {
            Toast.show("ตัดวิดีโอไม่สำเร็จ: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", tint: .red)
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
            Toast.show("จับภาพเฟรมไม่สำเร็จ", symbol: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    func copyFile() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        Toast.show("คัดลอกไฟล์วิดีโอแล้ว", symbol: "doc.on.clipboard.fill")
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(controller.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(controller.infoText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 84)

                Spacer()

                Button { Task { await controller.captureFrame() } } label: {
                    Label("จับภาพเฟรมนี้", systemImage: "camera.viewfinder")
                }
                .help("เปิดเฟรมปัจจุบันใน Editor เพื่อวาดวง")

                Button(action: controller.revealInFinder) {
                    Image(systemName: "folder")
                }
                .help("แสดงใน Finder")

                Button(action: controller.copyFile) {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.glass)
                .keyboardShortcut("c", modifiers: .command)
                .help("คัดลอกไฟล์ (⌘C) แล้ววางใน Jira / Slack ได้เลย")

                Button { Task { await controller.trim() } } label: {
                    Label("ตัดวิดีโอ", systemImage: "scissors")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut("t", modifiers: .command)
                .help("ตัดหัว/ท้ายวิดีโอ (⌘T)")
                .disabled(controller.isExporting)
            }
            .controlSize(.large)
            .padding(.trailing, 14)
            .frame(height: 52)

            PlayerViewRepresentable(controller: controller)
                .overlay {
                    if controller.isExporting {
                        ProgressView("กำลังบันทึกวิดีโอที่ตัด…")
                            .padding(20)
                            .glassEffect(in: .rect(cornerRadius: 16))
                    }
                }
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
