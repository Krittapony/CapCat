import SwiftUI
import ScreenCaptureKit

/// A screenshot or recording in the save folder.
struct CaptureItem: Identifiable, Hashable {
    let url: URL
    let date: Date

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var isVideo: Bool { CaptureItem.videoExtensions.contains(url.pathExtension.lowercased()) }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg"]
    static let videoExtensions: Set<String> = ["mov", "mp4"]
}

/// The last selected area, so testers can re-capture exactly the same region.
struct PreviousArea {
    let displayID: CGDirectDisplayID
    let rect: CGRect
}

/// Central coordinator for capturing, recording, exporting and the recents list.
@Observable
final class AppModel {
    static let shared = AppModel()

    let settings = AppSettings.shared
    let recorder = ScreenRecorder()
    let replay = ReplayBuffer()
    var recents: [CaptureItem] = []
    var previousArea: PreviousArea?

    @ObservationIgnored private var isSelecting = false

    private init() {}

    func bootstrap() {
        HotKeyManager.shared.onAction = { [weak self] action in
            self?.perform(action)
        }
        HotKeyManager.shared.register(settings.hotKeys)
        recorder.onFinish = { [weak self] url, error in
            self?.recordingFinished(url: url, error: error)
        }
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
        reloadRecents()

        // The replay stream stops on sleep and display changes; bring it back automatically.
        let restart: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in await AppModel.shared.restartInstantReplayIfNeeded() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: restart)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: restart)
        Task { await updateInstantReplay() }
    }

    // MARK: - Actions

    /// `delay` gives menus time to disappear before the screen is captured.
    func perform(_ action: HotKeyAction, delay: Duration = .zero) {
        Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            switch action {
            case .captureArea: await captureArea()
            case .captureFullScreen: await captureFullScreen()
            case .capturePreviousArea: await capturePreviousArea()
            case .captureText: await captureText()
            case .saveReplay: await saveReplay()
            case .recordArea: await toggleRecording(selectArea: true)
            case .recordFullScreen: await toggleRecording(selectArea: false)
            }
        }
    }

    func captureArea() async {
        guard let (image, scale) = await selectAndCrop(purpose: .screenshot) else { return }
        await handleCaptured(image, scale: scale)
    }

    /// OCR: select an area, recognize the text and put it on the clipboard.
    func captureText() async {
        guard let (image, _) = await selectAndCrop(purpose: .text) else { return }
        do {
            let text = TextRecognizer.plainText(from: try await TextRecognizer.recognize(image))
            guard !text.isEmpty else {
                Toast.show("ไม่พบข้อความในพื้นที่ที่เลือก", symbol: "text.magnifyingglass", tint: .orange)
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let lineCount = text.components(separatedBy: "\n").count
            let preview = text.replacingOccurrences(of: "\n", with: " ").prefix(60)
            Toast.show("คัดลอกข้อความแล้ว (\(lineCount) บรรทัด): \(preview)", symbol: "text.viewfinder", tint: .green)
        } catch {
            present(error)
        }
    }

    /// Freezes all screens, lets the user drag an area and returns the cropped image.
    private func selectAndCrop(purpose: SelectionPurpose) async -> (CGImage, CGFloat)? {
        guard !isSelecting, !recorder.isRecording else { return nil }
        isSelecting = true
        defer { isSelecting = false }
        do {
            let snapshots = try await ScreenCaptureService.snapshotAllDisplays()
            guard !snapshots.isEmpty else { throw CaptureError.displayNotFound }
            guard let result = await SelectionOverlayController.select(
                screens: snapshots.map { ($0.screen, $0.image) },
                purpose: purpose
            ), let snapshot = snapshots.first(where: { $0.screen == result.screen }) else { return nil }

            let scale = CGFloat(snapshot.image.width) / result.screen.frame.width
            var image = snapshot.image
            if let rect = result.rect {
                let pixelRect = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                       width: rect.width * scale, height: rect.height * scale).integral
                image = snapshot.image.cropping(to: pixelRect) ?? snapshot.image
                if purpose == .screenshot, let id = result.screen.displayID {
                    previousArea = PreviousArea(displayID: id, rect: rect)
                }
            }
            return (image, scale)
        } catch {
            present(error)
            return nil
        }
    }

    func captureFullScreen() async {
        let screen = NSScreen.underMouse
        do {
            let image = try await ScreenCaptureService.capture(screen: screen, rect: nil)
            await handleCaptured(image, scale: screen.backingScaleFactor)
        } catch {
            present(error)
        }
    }

    func capturePreviousArea() async {
        guard let area = previousArea,
              let screen = NSScreen.screens.first(where: { $0.displayID == area.displayID }) else {
            await captureArea()
            return
        }
        do {
            let image = try await ScreenCaptureService.capture(screen: screen, rect: area.rect)
            await handleCaptured(image, scale: screen.backingScaleFactor)
        } catch {
            present(error)
        }
    }

    private func handleCaptured(_ capturedImage: CGImage, scale: CGFloat) async {
        ShutterSound.play()
        if settings.afterCapture == .openEditor {
            // The editor applies auto-blur itself so it can be undone there.
            EditorWindowManager.open(image: capturedImage, scale: scale)
            return
        }
        let image = await autoRedacted(capturedImage, scale: scale)
        switch settings.afterCapture {
        case .openEditor:
            break
        case .copy:
            copy(image, scale: scale)
            Toast.show("คัดลอกภาพแล้ว", symbol: "doc.on.clipboard.fill")
        case .save:
            if save(image) != nil { Toast.show("บันทึกภาพแล้ว", symbol: "square.and.arrow.down.fill") }
        case .copyAndSave:
            copy(image, scale: scale)
            if save(image) != nil { Toast.show("คัดลอกและบันทึกแล้ว", symbol: "checkmark.circle.fill") }
        }
    }

    /// Applies auto-blur for captures that skip the editor, so sensitive data never reaches the clipboard.
    private func autoRedacted(_ image: CGImage, scale: CGFloat) async -> CGImage {
        guard settings.autoRedactEnabled else { return image }
        let model = EditorModel(image: image, pixelScale: scale)
        let count = await model.autoRedact()
        return count > 0 ? model.renderImage() : image
    }

    // MARK: - Instant Replay

    func updateInstantReplay() async {
        if settings.instantReplayEnabled {
            do {
                try await replay.start()
            } catch {
                settings.instantReplayEnabled = false
                present(error)
            }
        } else {
            await replay.stop()
        }
    }

    func restartInstantReplayIfNeeded() async {
        guard settings.instantReplayEnabled else { return }
        try? await replay.restart()
    }

    func saveReplay() async {
        guard ReplayBuffer.isSupported else {
            Toast.show("Instant Replay ต้องใช้ macOS 27 ขึ้นไป", symbol: "exclamationmark.triangle.fill", tint: .orange)
            return
        }
        guard replay.isBuffering else {
            settings.instantReplayEnabled = true
            Toast.show("เปิด Instant Replay แล้ว — เมื่อเจอบั๊กกดอีกครั้งเพื่อเก็บคลิปย้อนหลัง", symbol: "gobackward", tint: .orange)
            return
        }
        do {
            let url = try makeFileURL(prefix: "Replay", fileExtension: "mov")
            try await replay.exportClip(to: url, duration: TimeInterval(settings.replayDuration))
            ShutterSound.play()
            videoSaved(url, message: "เก็บคลิป \(settings.replayDuration) วินาทีล่าสุดแล้ว • คัดลอกไฟล์ไว้ในคลิปบอร์ด")
        } catch {
            present(error)
        }
    }

    // MARK: - Recording

    func toggleRecording(selectArea: Bool) async {
        if recorder.isRecording {
            await stopRecording()
            return
        }
        guard !isSelecting else { return }
        isSelecting = true
        defer { isSelecting = false }

        var screen = NSScreen.underMouse
        var area: CGRect?
        if selectArea {
            guard let result = await SelectionOverlayController.select(
                screens: NSScreen.screens.map { ($0, nil) },
                purpose: .recording
            ) else { return }
            screen = result.screen
            area = result.rect
        }

        do {
            RecordingHUD.show(on: screen, area: area)
            // Let the window server publish the HUD so it can be excluded from the stream.
            try? await Task.sleep(for: .milliseconds(150))
            let content = try await ScreenCaptureService.shareableContent()
            guard let display = ScreenCaptureService.display(for: screen, in: content) else {
                throw CaptureError.displayNotFound
            }
            let url = try makeFileURL(prefix: "Recording", fileExtension: "mov")
            try await recorder.start(
                display: display,
                screen: screen,
                area: area,
                excluding: ScreenCaptureService.excludedWindows(in: content),
                to: url
            )
        } catch {
            RecordingHUD.hide()
            present(error)
        }
    }

    func stopRecording() async {
        RecordingHUD.hide()
        await recorder.stop()
    }

    private func recordingFinished(url: URL?, error: Error?) {
        RecordingHUD.hide()
        if let url, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            videoSaved(url, message: "บันทึกวิดีโอแล้ว • คัดลอกไฟล์ไว้ในคลิปบอร์ด")
        } else if let error {
            present(error)
        }
    }

    private func videoSaved(_ url: URL, message: String) {
        insertRecent(url)
        // Put the file on the clipboard so it can be pasted straight into Jira or Slack.
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        Toast.show(message, symbol: "film.fill", tint: .red)
        if settings.openVideoAfterRecording {
            VideoPlayerWindowManager.open(url: url)
        }
    }

    // MARK: - Export

    func copy(_ image: CGImage, scale: CGFloat) {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let png = rep.representation(using: .png, properties: [:]) {
            pasteboard.setData(png, forType: .png)
        }
        if let tiff = rep.tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }
    }

    @discardableResult
    func save(_ image: CGImage, to destination: URL? = nil) -> URL? {
        do {
            let format = settings.imageFormat
            let url = try destination ?? makeFileURL(prefix: "Screenshot", fileExtension: format.fileExtension)
            let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
            let rep = NSBitmapImageRep(cgImage: image)
            guard let data = rep.representation(using: isJPEG ? .jpeg : .png,
                                                properties: isJPEG ? [.compressionFactor: 0.9] : [:]) else {
                throw CaptureError.encodingFailed
            }
            try data.write(to: url, options: .atomic)
            insertRecent(url)
            return url
        } catch {
            present(error)
            return nil
        }
    }

    private func makeFileURL(prefix: String, fileExtension: String) throws -> URL {
        let folder = settings.saveFolderURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "\(prefix) \(formatter.string(from: .now))"
        var url = folder.appending(path: "\(base).\(fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(base) (\(counter)).\(fileExtension)")
            counter += 1
        }
        return url
    }

    // MARK: - Recents

    func reloadRecents() {
        let allowed = CaptureItem.imageExtensions.union(CaptureItem.videoExtensions)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: settings.saveFolderURL,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            recents = []
            return
        }
        recents = urls
            .filter { allowed.contains($0.pathExtension.lowercased()) }
            .map { CaptureItem(url: $0, date: (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.date > $1.date }
            .prefix(60)
            .map { $0 }
    }

    /// Adds a file created elsewhere (e.g. a trimmed video) to the recents list.
    func registerSavedFile(_ url: URL) {
        insertRecent(url)
    }

    private func insertRecent(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == settings.saveFolderURL.standardizedFileURL else { return }
        recents.removeAll { $0.url == url }
        recents.insert(CaptureItem(url: url, date: .now), at: 0)
    }

    func open(_ item: CaptureItem) {
        if item.isVideo {
            VideoPlayerWindowManager.open(url: item.url)
        } else if let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            EditorWindowManager.open(image: image, scale: NSScreen.main?.backingScaleFactor ?? 2)
        }
    }

    func copyItem(_ item: CaptureItem) {
        if !item.isVideo,
           let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            copy(image, scale: NSScreen.main?.backingScaleFactor ?? 2)
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item.url as NSURL])
        }
        Toast.show("คัดลอกแล้ว", symbol: "doc.on.clipboard.fill")
    }

    func reveal(_ item: CaptureItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func trash(_ item: CaptureItem) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        recents.removeAll { $0.id == item.id }
    }

    func openSaveFolder() {
        try? FileManager.default.createDirectory(at: settings.saveFolderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.saveFolderURL)
    }

    // MARK: - Errors

    private func present(_ error: Error) {
        let alert = NSAlert()
        if !CGPreflightScreenCaptureAccess() {
            alert.messageText = "ต้องอนุญาตการบันทึกหน้าจอ"
            alert.informativeText = "เปิด System Settings › Privacy & Security › Screen & System Audio Recording แล้วเปิดสิทธิ์ให้ TesterCap จากนั้นเปิดแอปใหม่"
            alert.addButton(withTitle: "เปิด System Settings")
            alert.addButton(withTitle: "ยกเลิก")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else {
            alert.messageText = "เกิดข้อผิดพลาด"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }
}
