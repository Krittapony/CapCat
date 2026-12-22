import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Sizes a video can be exported as, for attaching to Jira / Teams / bug reports.
enum VideoExportOption: String, CaseIterable, Identifiable {
    case gifSmall, gifMedium, gifLarge
    case mp4Small, mp4HD, mp4FullHD, mp4Original

    var id: String { rawValue }

    static let gifOptions: [VideoExportOption] = [.gifSmall, .gifMedium, .gifLarge]
    static let mp4Options: [VideoExportOption] = [.mp4Small, .mp4HD, .mp4FullHD, .mp4Original]

    var isGIF: Bool { Self.gifOptions.contains(self) }

    var title: String {
        switch self {
        case .gifSmall: L("GIF เล็ก (กว้าง 480px, 10 fps)", "GIF Small (480px wide, 10 fps)")
        case .gifMedium: L("GIF กลาง (กว้าง 720px, 12 fps)", "GIF Medium (720px wide, 12 fps)")
        case .gifLarge: L("GIF ใหญ่ (กว้าง 960px, 15 fps)", "GIF Large (960px wide, 15 fps)")
        case .mp4Small: L("MP4 เล็ก (640px)", "MP4 Small (640px)")
        case .mp4HD: "MP4 720p"
        case .mp4FullHD: "MP4 1080p"
        case .mp4Original: L("MP4 ขนาดเดิม", "MP4 Original size")
        }
    }

    /// Short tag added to the file name, e.g. "Recording (GIF 720).gif".
    var fileTag: String {
        switch self {
        case .gifSmall: "GIF 480"
        case .gifMedium: "GIF 720"
        case .gifLarge: "GIF 960"
        case .mp4Small: "640"
        case .mp4HD: "720p"
        case .mp4FullHD: "1080p"
        case .mp4Original: "MP4"
        }
    }

    var fileExtension: String { isGIF ? "gif" : "mp4" }

    /// GIF: maximum frame width and frame rate.
    var gifSettings: (width: CGFloat, fps: Double) {
        switch self {
        case .gifSmall: (480, 10)
        case .gifMedium: (720, 12)
        default: (960, 15)
        }
    }

    /// MP4: AVFoundation preset (scales to fit, keeping the aspect ratio).
    var mp4Preset: String {
        switch self {
        case .mp4Small: AVAssetExportPreset640x480
        case .mp4HD: AVAssetExportPreset1280x720
        case .mp4FullHD: AVAssetExportPreset1920x1080
        default: AVAssetExportPresetHighestQuality
        }
    }
}

/// Converts a recording to an animated GIF or a resized MP4. Pure engine: no UI.
enum VideoExporter {
    /// GIFs get huge fast; above this many frames the frame rate is lowered automatically.
    static let maxGIFFrames = 600

    /// `progress` gets 0…1 (GIF only; MP4 reports nothing until done).
    static func export(_ source: URL, as option: VideoExportOption, to output: URL,
                       progress: @escaping (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: output)
        if option.isGIF {
            try await makeGIF(from: source, to: output, settings: option.gifSettings, progress: progress)
        } else {
            guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: option.mp4Preset) else {
                throw CocoaError(.fileWriteUnknown)
            }
            session.shouldOptimizeForNetworkUse = true
            try await session.export(to: output, as: .mp4)
        }
    }

    private static func makeGIF(from source: URL, to output: URL, settings: (width: CGFloat, fps: Double),
                                progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0 else { throw CocoaError(.fileReadCorruptFile) }

        var fps = settings.fps
        if duration * fps > Double(maxGIFFrames) { fps = max(2, Double(maxGIFFrames) / duration) }
        let frameCount = max(1, Int(duration * fps))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // Height 0 = keep the aspect ratio.
        generator.maximumSize = CGSize(width: settings.width, height: 0)
        let tolerance = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Loop forever.
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
        let delay = 1 / fps
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ] as CFDictionary

        let times = (0..<frameCount).map { CMTime(seconds: Double($0) / fps, preferredTimescale: 600) }
        var done = 0
        for await result in generator.images(for: times) {
            if let image = try? result.image {
                CGImageDestinationAddImage(destination, image, frameProperties)
            }
            done += 1
            progress(Double(done) / Double(frameCount))
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
