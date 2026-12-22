import AppKit
import AVFoundation
import ScreenCaptureKit

/// Records a display (or part of it) to a .mov file using SCRecordingOutput.
///
/// Pause/resume: SCRecordingOutput can't pause, so each "take" is written to its own
/// segment file. Pausing detaches the recording output (which finalizes that segment)
/// while the stream keeps running; resuming attaches a new output to a new segment.
/// On stop the segments are joined (passthrough, no re-encode) into the final file.
@Observable
final class ScreenRecorder: NSObject {
    private(set) var isRecording = false
    private(set) var isPaused = false
    private(set) var startDate: Date?

    /// Called once the file is finalized (or recording failed).
    @ObservationIgnored var onFinish: ((URL?, Error?) -> Void)?

    @ObservationIgnored private var stream: SCStream?
    /// The output writing the current segment; nil while paused.
    @ObservationIgnored private var recordingOutput: SCRecordingOutput?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var segmentFolder: URL?
    @ObservationIgnored private var segments: [URL] = []
    @ObservationIgnored private var pausedTotal: TimeInterval = 0
    @ObservationIgnored private var pauseStart: Date?
    @ObservationIgnored private var isFinishing = false
    /// Waiters for a segment to be finalized, keyed by its recording output.
    @ObservationIgnored private var segmentWaiters: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private let sink = FrameSink()
    @ObservationIgnored private let sampleQueue = DispatchQueue(label: "CapCat.recording.samples")

    func start(display: SCDisplay, screen: NSScreen, area: CGRect?, excluding windows: [SCWindow], to url: URL) async throws {
        let settings = AppSettings.shared
        let filter = SCContentFilter(display: display, excludingWindows: windows)
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        let region = area ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
        if let area { config.sourceRect = area }
        // Resolution from Settings › Video (always even, as H.264 requires).
        let pixels = settings.videoResolution.pixelSize(for: region.size, scale: scale)
        config.width = pixels.width
        config.height = pixels.height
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

        let folder = FileManager.default.temporaryDirectory
            .appending(path: "CapCat-segments-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        self.stream = stream
        fileURL = url
        segmentFolder = folder
        segments = []
        pausedTotal = 0
        pauseStart = nil
        isFinishing = false

        do {
            try addSegmentOutput(to: stream)
            try await stream.startCapture()
        } catch {
            cleanUp()
            throw error
        }
        isRecording = true
        isPaused = false
        startDate = .now
    }

    /// Recorded time so far, not counting pauses.
    func elapsed(at date: Date) -> TimeInterval {
        guard let startDate else { return 0 }
        let currentPause = pauseStart.map { date.timeIntervalSince($0) } ?? 0
        return max(0, date.timeIntervalSince(startDate) - pausedTotal - currentPause)
    }

    /// "mm:ss" of `elapsed(at:)`, shared by the HUD, menu bar and main window.
    func elapsedText(at date: Date) -> String {
        let seconds = Int(elapsed(at: date))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func togglePause() async {
        if isPaused { resume() } else { await pause() }
    }

    func pause() async {
        guard isRecording, !isPaused, let stream, let output = recordingOutput else { return }
        isPaused = true
        pauseStart = .now
        recordingOutput = nil
        await closeSegment(output, of: stream)
    }

    func resume() {
        guard isRecording, isPaused, let stream else { return }
        do {
            try addSegmentOutput(to: stream)
        } catch {
            Task { await finishWithError(error) }
            return
        }
        if let pauseStart { pausedTotal += Date.now.timeIntervalSince(pauseStart) }
        pauseStart = nil
        isPaused = false
    }

    func stop() async {
        guard let stream, !isFinishing else { return }
        isFinishing = true
        isRecording = false
        if let output = recordingOutput {
            recordingOutput = nil
            await closeSegment(output, of: stream)
        }
        try? await stream.stopCapture()

        let finalURL = fileURL
        var resultError: Error?
        if let finalURL {
            do {
                try await join(existingSegments(), into: finalURL)
            } catch {
                resultError = error
            }
        }
        cleanUp()
        onFinish?(resultError == nil ? finalURL : nil, resultError)
    }

    // MARK: - Segments

    private func addSegmentOutput(to stream: SCStream) throws {
        guard let segmentFolder else { return }
        let url = segmentFolder.appending(path: "part-\(segments.count + 1).mov")
        let outputConfig = SCRecordingOutputConfiguration()
        outputConfig.outputURL = url
        outputConfig.outputFileType = .mov
        outputConfig.videoCodecType = .h264
        let output = SCRecordingOutput(configuration: outputConfig, delegate: self)
        try stream.addRecordingOutput(output)
        recordingOutput = output
        segments.append(url)
    }

    private func existingSegments() -> [URL] {
        segments.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    /// Detaches an output and waits (max 3 s) until its segment file is finalized.
    private func closeSegment(_ output: SCRecordingOutput, of stream: SCStream) async {
        let key = ObjectIdentifier(output)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            segmentWaiters[key] = continuation
            do {
                try stream.removeRecordingOutput(output)
            } catch {
                segmentWaiters.removeValue(forKey: key)?.resume()
                return
            }
            // Safety net in case the delegate never reports completion.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                self.segmentWaiters.removeValue(forKey: key)?.resume()
            }
        }
    }

    private func segmentFinished(_ output: SCRecordingOutput) {
        segmentWaiters.removeValue(forKey: ObjectIdentifier(output))?.resume()
    }

    /// One segment is moved into place; several are joined without re-encoding.
    private func join(_ parts: [URL], into url: URL) async throws {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        guard !parts.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        if parts.count == 1 {
            try fm.moveItem(at: parts[0], to: url)
            return
        }

        let composition = AVMutableComposition()
        let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        var audioTrack: AVMutableCompositionTrack?
        var cursor = CMTime.zero

        for part in parts {
            let asset = AVURLAsset(url: part)
            let duration = try await asset.load(.duration)
            guard duration > .zero else { continue }
            let range = CMTimeRange(start: .zero, duration: duration)
            if let source = try await asset.loadTracks(withMediaType: .video).first {
                try videoTrack?.insertTimeRange(range, of: source, at: cursor)
            }
            if let source = try await asset.loadTracks(withMediaType: .audio).first {
                if audioTrack == nil {
                    audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                }
                try audioTrack?.insertTimeRange(range, of: source, at: cursor)
            }
            cursor = cursor + duration
        }

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try await export.export(to: url, as: .mov)
    }

    // MARK: - Finish

    /// The stream itself died (e.g. display unplugged): keep whatever was recorded.
    private func finishWithError(_ error: Error) async {
        guard stream != nil, !isFinishing else { return }
        isFinishing = true
        isRecording = false
        let finalURL = fileURL
        var saved = false
        if let finalURL, (try? await join(existingSegments(), into: finalURL)) != nil { saved = true }
        cleanUp()
        onFinish?(saved ? finalURL : nil, saved ? nil : error)
    }

    private func cleanUp() {
        for continuation in segmentWaiters.values { continuation.resume() }
        segmentWaiters.removeAll()
        if let segmentFolder { try? FileManager.default.removeItem(at: segmentFolder) }
        stream = nil
        recordingOutput = nil
        fileURL = nil
        segmentFolder = nil
        segments = []
        isRecording = false
        isPaused = false
        isFinishing = false
        startDate = nil
        pauseStart = nil
        pausedTotal = 0
    }
}

extension ScreenRecorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in await self.finishWithError(error) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.segmentFinished(recordingOutput) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in
            self.segmentFinished(recordingOutput)
            // A failure on the segment currently being written ends the recording.
            if recordingOutput === self.recordingOutput { await self.finishWithError(error) }
        }
    }
}

/// Discards raw frames; SCRecordingOutput handles writing the file.
private final class FrameSink: NSObject, SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}
}
