import AppKit
import ScreenCaptureKit

enum ReplayError: LocalizedError {
    case notBuffering
    case unsupported

    var errorDescription: String? {
        switch self {
        case .notBuffering: L("Instant Replay ยังไม่ได้เริ่มทำงาน", "Instant Replay isn't running")
        case .unsupported: L("Instant Replay ต้องใช้ macOS 27 ขึ้นไป", "Instant Replay requires macOS 27 or later")
        }
    }
}

/// Keeps the last few seconds of the main display in a rolling in-memory buffer,
/// so a bug that already happened can still be saved as a clip.
@Observable
final class ReplayBuffer: NSObject {
    private(set) var isBuffering = false

    /// SCClipBufferingOutput is new in macOS 27.
    static var isSupported: Bool {
        if #available(macOS 27, *) { true } else { false }
    }

    @ObservationIgnored private var stream: SCStream?
    /// Holds an SCClipBufferingOutput; typed loosely so the class still builds for macOS 26.
    @ObservationIgnored private var clipOutput: AnyObject?
    @ObservationIgnored private let sink = ReplayFrameSink()
    @ObservationIgnored private let sampleQueue = DispatchQueue(label: "CapCat.replay.samples")

    func start() async throws {
        guard stream == nil else { return }
        guard #available(macOS 27, *) else { throw ReplayError.unsupported }
        let settings = AppSettings.shared
        // The primary display (the one with the menu bar).
        let screen = NSScreen.screens.first ?? NSScreen.underMouse
        let content = try await ScreenCaptureService.shareableContent()
        guard let display = ScreenCaptureService.display(for: screen, in: content) else {
            throw CaptureError.displayNotFound
        }

        // Our own windows (HUD, toasts, editor) never belong in a bug clip.
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])

        let config = SCStreamConfiguration()
        let pixels = AppSettings.shared.videoResolution.pixelSize(
            for: CGSize(width: display.width, height: display.height), scale: screen.backingScaleFactor)
        config.width = pixels.width
        config.height = pixels.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = settings.showCursor
        config.showMouseClicks = settings.showMouseClicks
        config.queueDepth = 6

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()

        // Clip buffering can only be attached once the stream is running.
        let output = SCClipBufferingOutput(delegate: self)
        try stream.addClipBufferingOutput(output)

        self.stream = stream
        clipOutput = output
        isBuffering = true
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        clipOutput = nil
        isBuffering = false
        try? await stream.stopCapture()
    }

    func restart() async throws {
        await stop()
        try await start()
    }

    func exportClip(to url: URL, duration: TimeInterval) async throws {
        guard #available(macOS 27, *) else { throw ReplayError.unsupported }
        guard let clipOutput = clipOutput as? SCClipBufferingOutput else { throw ReplayError.notBuffering }
        try await clipOutput.exportClip(to: url, duration: min(15, duration))
    }

    private func handleUnexpectedStop() {
        stream = nil
        clipOutput = nil
        isBuffering = false
    }
}

extension ReplayBuffer: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.handleUnexpectedStop() }
    }
}

@available(macOS 27, *)
extension ReplayBuffer: SCClipBufferingOutputDelegate {}

private final class ReplayFrameSink: NSObject, SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}
}
