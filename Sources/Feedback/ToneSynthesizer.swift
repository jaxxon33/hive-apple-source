import Foundation

/// Synthesizes short, quiet, warm PCM WAV chimes in memory so Hive needs no
/// bundled audio files and stays identical across Apple platforms.
enum ToneSynthesizer {
    static let sampleRate: Int = 44_100
    static let maxAmplitude: Double = 0.28

    struct Note: Equatable {
        let start: Double
        let duration: Double
        let frequency: Double
        let amplitude: Double
        let harmonicMix: Double
    }

    static func recipe(for cue: FeedbackCue) -> [Note]? {
        switch cue {
        case .sent:
            // Quick, crisp upward fourth.
            return [
                Note(start: 0.000, duration: 0.065, frequency: 783.99, amplitude: 0.16, harmonicMix: 0.12),
                Note(start: 0.038, duration: 0.095, frequency: 1046.50, amplitude: 0.18, harmonicMix: 0.14),
            ]
        case .settled:
            // Calm, resolving fifth.
            return [
                Note(start: 0.000, duration: 0.080, frequency: 523.25, amplitude: 0.15, harmonicMix: 0.10),
                Note(start: 0.048, duration: 0.130, frequency: 783.99, amplitude: 0.16, harmonicMix: 0.10),
            ]
        case .undo:
            // Gentle descending step back.
            return [
                Note(start: 0.000, duration: 0.065, frequency: 783.99, amplitude: 0.15, harmonicMix: 0.10),
                Note(start: 0.045, duration: 0.105, frequency: 587.33, amplitude: 0.15, harmonicMix: 0.08),
            ]
        case .failed:
            // Low, soft downward double-note; clearly an error without startling.
            return [
                Note(start: 0.000, duration: 0.085, frequency: 293.66, amplitude: 0.18, harmonicMix: 0.08),
                Note(start: 0.065, duration: 0.120, frequency: 246.94, amplitude: 0.18, harmonicMix: 0.06),
            ]
        case .replyInThread:
            // Subtle single droplet for a reply in the thread already on screen.
            return [
                Note(start: 0.000, duration: 0.110, frequency: 880.00, amplitude: 0.15, harmonicMix: 0.10),
            ]
        case .done:
            // Soft major-third chime for "done" updates.
            return [
                Note(start: 0.000, duration: 0.085, frequency: 698.46, amplitude: 0.14, harmonicMix: 0.10),
                Note(start: 0.055, duration: 0.145, frequency: 880.00, amplitude: 0.15, harmonicMix: 0.10),
            ]
        case .needsYou:
            // Clear, friendly rising fifth for alerts that need attention.
            return [
                Note(start: 0.000, duration: 0.085, frequency: 659.25, amplitude: 0.16, harmonicMix: 0.14),
                Note(start: 0.065, duration: 0.165, frequency: 987.77, amplitude: 0.19, harmonicMix: 0.18),
            ]
        case .swipeThreshold, .choiceTap, .voiceStart, .voiceStop:
            return nil
        }
    }

    static func wavData(for cue: FeedbackCue) -> Data? {
        guard let notes = recipe(for: cue), !notes.isEmpty else { return nil }
        return encodeWAV(samples: render(notes: notes))
    }

    static func render(notes: [Note]) -> [Int16] {
        let totalDuration = notes.map { $0.start + $0.duration }.max() ?? 0
        let sampleCount = max(1, Int((totalDuration * Double(sampleRate)).rounded(.up)))
        var mix = [Double](repeating: 0, count: sampleCount)
        let twoPi = 2.0 * Double.pi

        for note in notes {
            let startIndex = max(0, Int((note.start * Double(sampleRate)).rounded()))
            let length = max(1, Int((note.duration * Double(sampleRate)).rounded()))
            let attack = min(0.008, note.duration * 0.25)
            let release = min(0.014, note.duration * 0.30)

            for offset in 0..<length {
                let index = startIndex + offset
                guard index < sampleCount else { break }
                let t = Double(offset) / Double(sampleRate)
                let remaining = note.duration - t

                let attackEnv: Double = t < attack ? 0.5 * (1.0 - cos(Double.pi * t / attack)) : 1.0
                let releaseEnv: Double = remaining < release ? 0.5 * (1.0 - cos(Double.pi * max(0, remaining) / release)) : 1.0
                let decay = exp(-4.2 * t / max(0.02, note.duration))
                let envelope = attackEnv * releaseEnv * decay

                let fundamental = sin(twoPi * note.frequency * t)
                let overtone = sin(twoPi * note.frequency * 2.0 * t) * exp(-8.0 * t / max(0.02, note.duration))
                let sample = (fundamental + note.harmonicMix * overtone) * note.amplitude * envelope
                mix[index] += sample
            }
        }

        let scale = Double(Int16.max)
        return mix.map { value in
            let clamped = max(-maxAmplitude, min(maxAmplitude, value))
            return Int16((clamped * scale).rounded())
        }
    }

    static func encodeWAV(samples: [Int16]) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let riffSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, riffSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1)) // PCM
        appendLE(&data, numChannels)
        appendLE(&data, UInt32(sampleRate))
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataSize)

        for sample in samples {
            appendLE(&data, sample)
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
}
