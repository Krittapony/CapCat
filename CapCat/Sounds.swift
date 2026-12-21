import AppKit
import AVFoundation

enum SoundEvent {
    case capture
    case save
}

/// Plays the capture/save feedback sound chosen in Settings.
enum CaptureSoundPlayer {
    private static var player: AVAudioPlayer?

    private static let shutter: NSSound? = {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Grab.aif"
        return NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: "Tink")
    }()

    static func play(_ event: SoundEvent = .capture) {
        switch AppSettings.shared.captureSound {
        case .off:
            return
        case .shutter:
            shutter?.stop()
            shutter?.play()
        case .cat:
            // A different meow every time; saving sounds a little happier (higher).
            let pitch = event == .save ? Double.random(in: 1.12...1.4) : Double.random(in: 0.78...1.12)
            let duration = event == .save ? Double.random(in: 0.26...0.36) : Double.random(in: 0.34...0.5)
            guard let data = MeowSynth.wav(pitch: pitch, duration: duration),
                  let meow = try? AVAudioPlayer(data: data) else { return }
            meow.volume = 0.6
            player = meow
            meow.play()
        }
    }
}

/// Synthesizes a short cartoon "meow": a pitch that rises then falls, with the vowel
/// sweeping from "ee" to "ow", light vibrato and a soft envelope.
enum MeowSynth {
    static func wav(pitch: Double, duration: Double, sampleRate: Double = 44_100) -> Data? {
        let count = Int(sampleRate * duration)
        guard count > 0 else { return nil }
        var samples = [Double](repeating: 0, count: count)
        let base = 560 * pitch
        let vibratoRate = Double.random(in: 5...7)
        var phase = 0.0

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let x = t / duration

            // "mi" rises, "ow" falls.
            let contour = x < 0.28 ? 0.82 + 0.5 * (x / 0.28) : 1.32 - 0.62 * ((x - 0.28) / 0.72)
            let f0 = base * contour * (1 + 0.018 * sin(2 * .pi * vibratoRate * t))
            phase += 2 * .pi * f0 / sampleRate

            // Formants move from a bright "ee" to a rounder "ow".
            let f1 = 380 + 420 * sin(.pi * min(1, x * 1.15))
            let f2 = x < 0.3 ? 2400 - 700 * (x / 0.3) : 1700 - 850 * ((x - 0.3) / 0.7)

            var value = 0.0
            for harmonic in 1...14 {
                let frequency = f0 * Double(harmonic)
                guard frequency < sampleRate / 2 else { break }
                let gain = exp(-pow((frequency - f1) / 260, 2))
                    + 0.55 * exp(-pow((frequency - f2) / 420, 2))
                    + 0.04
                value += gain * sin(Double(harmonic) * phase) / Double(harmonic).squareRoot()
            }

            let attack = min(1, t / 0.03)
            let release = max(0, min(1, (duration - t) / 0.14))
            samples[i] = value * attack * release
        }

        // Normalize to a comfortable peak.
        let peak = samples.map(abs).max() ?? 1
        let scale = peak > 0 ? 0.7 / peak : 0
        let pcm = samples.map { Int16(max(-1, min(1, $0 * scale)) * Double(Int16.max)) }
        return wavData(pcm: pcm, sampleRate: Int(sampleRate))
    }

    /// 16-bit mono PCM WAV container.
    private static func wavData(pcm: [Int16], sampleRate: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        let byteCount = pcm.count * 2
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))              // PCM
        append(UInt16(1))              // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2)) // byte rate
        append(UInt16(2))              // block align
        append(UInt16(16))             // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(byteCount))
        for sample in pcm { append(sample) }
        return data
    }
}
