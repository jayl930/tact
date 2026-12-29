import Foundation

/// A voice heard only in short lines.
enum ShortVoice {
    /// A line from here on is long enough to tell the voice by.
    private static let clearLine = 4.0
    private static let clearSeconds = 10.0
    /// A shorter line is mostly silence around a syllable.
    private static let shortestLine = 1.0
    /// Less speech than this has no print worth comparing.
    static let minimumSeconds = 3.0
    /// Enough for a print; more only takes longer.
    private static let maximumSeconds = 60.0

    static func isShort(_ lines: [Utterance]) -> Bool {
        lines.map { $0.end - $0.start }.filter { $0 >= clearLine }.reduce(0, +) < clearSeconds
    }

    /// The lines one after the other.
    static func speech(of lines: [Utterance], in audio: AudioSamples) -> AudioSamples {
        var samples: [Float] = []
        for line in lines where line.end - line.start >= shortestLine && Double(samples.count) < maximumSeconds * AudioSamples.sampleRate {
            let start = min(max(0, Int(line.start * AudioSamples.sampleRate)), audio.samples.count)
            let end = min(max(start, Int(line.end * AudioSamples.sampleRate)), audio.samples.count)
            samples += audio.samples[start..<end]
        }
        return AudioSamples(samples: samples)
    }
}
