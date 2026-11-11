import AppKit
import AVFoundation
import ScreenCaptureKit

/// Records a display (or part of it) straight to a .mov file using SCRecordingOutput.
@Observable
final class ScreenRecorder: NSObject {
    private(set) var isRecording = false
    private(set) var startDate: Date?

    /// Called once the file is finalized (or recording failed).
    @ObservationIgnored var onFinish: ((URL?, Error?) -> Void)?

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var recordingOutput: SCRecordingOutput?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private let sink = FrameSink()
    @ObservationIgnored private let sampleQueue = DispatchQueue(label: "TesterCap.recording.samples")

    func start(display: SCDisplay, screen: NSScreen, area: CGRect?, excluding windows: [SCWindow], to url: URL) async throws {
        let settings = AppSettings.shared
        let filter = SCContentFilter(display: display, excludingWindows: windows)
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        let region = area ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
        if let area { config.sourceRect = area }
        // H.264 requires even dimensions.
        config.width = evenDimension(region.width * scale)
        config.height = evenDimension(region.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.videoFPS))
        config.showsCursor = settings.showCursor
        config.showMouseClicks = settings.showMouseClicks
        config.capturesAudio = settings.captureSystemAudio
        config.excludesCurrentProcessAudio = true
        config.queueDepth = 8

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        // A stream output must be attached for frames to flow into the recording output.
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sampleQueue)
        if settings.captureSystemAudio {
            try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sampleQueue)
        }

        let outputConfig = SCRecordingOutputConfiguration()
        outputConfig.outputURL = url
        outputConfig.outputFileType = .mov
        outputConfig.videoCodecType = .h264
        let output = SCRecordingOutput(configuration: outputConfig, delegate: self)
        try stream.addRecordingOutput(output)

        try await stream.startCapture()
        self.stream = stream
        recordingOutput = output
        fileURL = url
        isRecording = true
        startDate = .now
    }

    func stop() async {
        guard let stream else { return }
        isRecording = false
        try? await stream.stopCapture()
        // The delegate normally reports completion; this is a safety net if it never arrives.
        try? await Task.sleep(for: .seconds(2))
        finish(error: nil)
    }

    private func finish(error: Error?) {
        guard stream != nil else { return }
        let url = fileURL
        stream = nil
        recordingOutput = nil
        fileURL = nil
        isRecording = false
        startDate = nil
        onFinish?(url, error)
    }
}

extension ScreenRecorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.finish(error: error) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.finish(error: nil) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.finish(error: error) }
    }
}

/// Discards raw frames; SCRecordingOutput handles writing the file.
private final class FrameSink: NSObject, SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}
}
