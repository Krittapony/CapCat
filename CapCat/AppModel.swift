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
    /// Latest captures in the save folder (shown in the menu bar panel).
    var recents: [CaptureItem] = []
    /// The app in front when the last capture started, for the {app} file-name token.
    @ObservationIgnored private var captureSourceApp: String?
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
        recoverDrafts()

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
        // {app} in file names: the app being tested, or none when capturing from CapCat itself.
        if let front = NSWorkspace.shared.frontmostApplication {
            captureSourceApp = front.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front.localizedName
        }
        Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            switch action {
            case .captureArea: await captureArea()
            case .captureFullScreen: await captureFullScreen()
            case .capturePreviousArea: await capturePreviousArea()
            case .captureText: await captureText()
            case .saveReplay: await saveReplay()
            case .stepRecorder: await StepRecorder.shared.toggle()
            case .recordArea: await toggleRecording(selectArea: true)
            case .recordFullScreen: await toggleRecording(selectArea: false)
            case .pauseRecording:
                if recorder.isRecording {
                    await recorder.togglePause()
                } else {
                    Toast.show(L("ยังไม่ได้อัดวิดีโออยู่", "No video is recording"), symbol: "pause.circle", tint: Brand.primary)
                }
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
        Toast.show(L("กำลังอ่านข้อความ…", "Reading text…"), symbol: "text.viewfinder", tint: Brand.primary)
        do {
            let text = TextRecognizer.plainText(from: try await TextRecognizer.recognize(image))
            guard !text.isEmpty else {
                Toast.show(L("ไม่พบข้อความในพื้นที่ที่เลือก", "No text found in the selection"), symbol: "text.magnifyingglass", tint: .orange)
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let preview = text.replacingOccurrences(of: "\n", with: " ").prefix(60)
            Toast.show(L("คัดลอกข้อความแล้ว: \(preview)", "Copied text: \(preview)"), symbol: "text.viewfinder", tint: .green)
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
            // Read the window list before anything of ours is on screen.
            let windows = settings.autoSelectWindow ? WindowLocator.visibleWindows() : []
            let snapshots = try await ScreenCaptureService.snapshotAllDisplays()
            guard !snapshots.isEmpty else { throw CaptureError.displayNotFound }
            guard let result = await SelectionOverlayController.select(
                screens: snapshots.map { ($0.screen, $0.image) },
                windows: windows,
                purpose: purpose
            ), let snapshot = snapshots.first(where: { $0.screen == result.screen }) else { return nil }

            if purpose == .screenshot, let rect = result.rect, let id = result.screen.displayID {
                previousArea = PreviousArea(displayID: id, rect: rect)
            }
            // A clicked window is captured on its own (clean edges, nothing overlapping it).
            if purpose == .screenshot, let windowID = result.windowID,
               let windowCapture = try? await ScreenCaptureService.captureWindow(id: windowID) {
                return windowCapture
            }

            let scale = CGFloat(snapshot.image.width) / result.screen.frame.width
            var image = snapshot.image
            if let rect = result.rect {
                let pixelRect = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                       width: rect.width * scale, height: rect.height * scale).integral
                image = snapshot.image.cropping(to: pixelRect) ?? snapshot.image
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
        CaptureSoundPlayer.play(.capture)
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
            Toast.show(L("คัดลอกภาพแล้ว", "Image copied"), symbol: "doc.on.clipboard.fill")
        case .save:
            if save(image) != nil { Toast.show(L("บันทึกภาพแล้ว", "Image saved"), symbol: "square.and.arrow.down.fill") }
        case .copyAndSave:
            copy(image, scale: scale)
            if save(image) != nil { Toast.show(L("คัดลอกและบันทึกแล้ว", "Copied and saved"), symbol: "checkmark.circle.fill") }
        }
    }

    /// Applies auto-blur for captures that skip the editor, so sensitive data never reaches the clipboard.
    func autoRedacted(_ image: CGImage, scale: CGFloat) async -> CGImage {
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
            Toast.show(L("Instant Replay ต้องใช้ macOS 27 ขึ้นไป", "Instant Replay requires macOS 27 or later"), symbol: "exclamationmark.triangle.fill", tint: .orange)
            return
        }
        guard replay.isBuffering else {
            settings.instantReplayEnabled = true
            Toast.show(L("เปิด Instant Replay แล้ว", "Instant Replay is on"), symbol: "gobackward", tint: .orange)
            return
        }
        do {
            let url = try makeTemporaryVideoURL(prefix: "Replay")
            try await replay.exportClip(to: url, duration: TimeInterval(settings.replayDuration))
            CaptureSoundPlayer.play(.capture)
            videoReady(url)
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
            let windows = settings.autoSelectWindow ? WindowLocator.visibleWindows() : []
            guard let result = await SelectionOverlayController.select(
                screens: NSScreen.screens.map { ($0, nil) },
                windows: windows,
                purpose: .recording
            ) else { return }
            screen = result.screen
            area = result.rect
        }

        do {
            RecordingHUD.show(on: screen, area: area,
                              stopAction: selectArea ? .recordArea : .recordFullScreen)
            // Let the window server publish the HUD so it can be excluded from the stream.
            try? await Task.sleep(for: .milliseconds(150))
            let content = try await ScreenCaptureService.shareableContent()
            guard let display = ScreenCaptureService.display(for: screen, in: content) else {
                throw CaptureError.displayNotFound
            }
            let url = try makeTemporaryVideoURL(prefix: "Recording")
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
            CaptureSoundPlayer.play(.capture)
            videoReady(url)
        } else if let error {
            present(error)
        }
    }

    /// New videos start as unsaved drafts; the player saves them with ⌘S.
    private func videoReady(_ url: URL) {
        VideoPlayerWindowManager.open(url: url, isSaved: false)
    }

    /// Moves a draft video into the save folder. Returns the saved location.
    func saveVideo(from draft: URL) -> URL? {
        do {
            let folder = rootFolder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let base = draft.deletingPathExtension().lastPathComponent
            var destination = folder.appending(path: draft.lastPathComponent)
            var counter = 2
            while FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                destination = folder.appending(path: "\(base) (\(counter)).\(draft.pathExtension)")
                counter += 1
            }
            try FileManager.default.moveItem(at: draft, to: destination)
            insertRecent(destination)
            CaptureSoundPlayer.play(.save)
            return destination
        } catch {
            present(error)
            return nil
        }
    }

    /// Recordings left unsaved by a crash or quit are moved into the save folder, never deleted.
    private func recoverDrafts() {
        let drafts = (try? FileManager.default.contentsOfDirectory(at: Self.draftsFolder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        let videos = drafts.filter { CaptureItem.videoExtensions.contains($0.pathExtension.lowercased()) }
        guard !videos.isEmpty else { return }
        var recovered = 0
        for video in videos {
            let base = video.deletingPathExtension().lastPathComponent + " " + L("(กู้คืน)", "(recovered)")
            var destination = rootFolder.appending(path: "\(base).\(video.pathExtension)")
            var counter = 2
            while FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                destination = rootFolder.appending(path: "\(base) \(counter).\(video.pathExtension)")
                counter += 1
            }
            if (try? FileManager.default.moveItem(at: video, to: destination)) != nil { recovered += 1 }
        }
        if recovered > 0 {
            Toast.show(L("กู้คืนวิดีโอที่ยังไม่ได้บันทึก \(recovered) ไฟล์", "Recovered \(recovered) unsaved video(s)"),
                       symbol: "arrow.counterclockwise.circle.fill", tint: Brand.primary)
        }
    }

    /// Unsaved recordings live here until the user saves or discards them.
    static let draftsFolder = FileManager.default.temporaryDirectory.appending(path: "CapCat Drafts", directoryHint: .isDirectory)

    private func makeTemporaryVideoURL(prefix: String) throws -> URL {
        try FileManager.default.createDirectory(at: Self.draftsFolder, withIntermediateDirectories: true)
        return try makeFileURL(prefix: prefix, fileExtension: "mov", in: Self.draftsFolder)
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

    /// New files always go to the save folder from Settings, named with the pattern from Settings.
    private func makeFileURL(prefix: String, fileExtension: String, in folder: URL? = nil) throws -> URL {
        let folder = folder ?? rootFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))?.count ?? 0
        let base = FileNaming.baseName(pattern: settings.fileNamePattern, type: prefix,
                                       app: captureSourceApp, number: existing + 1)
        var url = folder.appending(path: "\(base).\(fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(base) (\(counter)).\(fileExtension)")
            counter += 1
        }
        return url
    }

    // MARK: - Recents

    var rootFolder: URL { settings.saveFolderURL.standardizedFileURL }

    /// Reloads the latest captures in the save folder.
    func reloadRecents() {
        let allowed = CaptureItem.imageExtensions.union(CaptureItem.videoExtensions)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: rootFolder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        recents = urls
            .filter { allowed.contains($0.pathExtension.lowercased()) }
            .map { CaptureItem(url: $0, date: (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.date > $1.date }
            .prefix(12)
            .map { $0 }
    }

    /// Adds a file created elsewhere (e.g. a trimmed video) to the lists.
    func registerSavedFile(_ url: URL) {
        insertRecent(url)
    }

    private func insertRecent(_ url: URL) {
        if url.deletingLastPathComponent().isSameLocation(as: rootFolder) {
            recents.removeAll { $0.url == url }
            recents.insert(CaptureItem(url: url, date: .now), at: 0)
        }
        FileBrowser.shared.reload()
    }

    func open(_ item: CaptureItem) {
        openFile(item.url)
    }

    /// Images open in the editor, videos in the player.
    func openFile(_ url: URL) {
        let item = CaptureItem(url: url, date: .now)
        if item.isVideo {
            VideoPlayerWindowManager.open(url: item.url)
        } else if let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            EditorWindowManager.open(image: image, scale: NSScreen.main?.backingScaleFactor ?? 2)
        }
    }

    func copyItem(_ item: CaptureItem) {
        copyFiles([item.url])
    }

    /// One image is copied as image data; anything else is copied as files.
    func copyFiles(_ urls: [URL]) {
        if urls.count == 1, let url = urls.first, !CaptureItem(url: url, date: .now).isVideo,
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            copy(image, scale: NSScreen.main?.backingScaleFactor ?? 2)
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
        }
        Toast.show(L("คัดลอกแล้ว", "Copied"), symbol: "doc.on.clipboard.fill")
    }

    func reveal(_ item: CaptureItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func trash(_ item: CaptureItem) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        recents.removeAll { $0.id == item.id }
    }

    func openSaveFolder() {
        let folder = FileBrowser.shared.currentFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    // MARK: - Errors

    private func present(_ error: Error) {
        let alert = NSAlert()
        if !CGPreflightScreenCaptureAccess() {
            alert.messageText = L("ต้องอนุญาตการบันทึกหน้าจอ", "Screen Recording permission needed")
            alert.informativeText = L("เปิดสิทธิ์ให้ CapCat ใน System Settings แล้วเปิดแอปใหม่", "Allow CapCat in System Settings, then reopen the app.")
            alert.addButton(withTitle: L("เปิด System Settings", "Open System Settings"))
            alert.addButton(withTitle: L("ยกเลิก", "Cancel"))
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else {
            alert.messageText = L("เกิดข้อผิดพลาด", "Something went wrong")
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }
}
