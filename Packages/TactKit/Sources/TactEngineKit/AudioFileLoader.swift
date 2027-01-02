import Accelerate
import AVFoundation

/// Decodes any audio file AVFoundation can read into 16 kHz mono floats. All channels count: in a
/// two-mic recording each person may be on their own.
public struct AudioFileLoader: AudioLoading {
    public init() {}

    public func load(path: String) throws -> AudioSamples {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)), file.length > 0 else {
            throw EngineError.unreadableAudio
        }
        let source = file.processingFormat
        guard let mono = Self.monoFormat(source.sampleRate), let target = Self.monoFormat(AudioSamples.sampleRate),
              let converter = AVAudioConverter(from: mono, to: target) else {
            throw EngineError.permanent("Unsupported audio format: \(path)")
        }

        let chunk: AVAudioFrameCount = 65_536
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(file.length) * AudioSamples.sampleRate / source.sampleRate))
        let reader = FileReader(file: file, mono: mono)

        while let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: chunk) {
            let status = converter.convert(to: output, error: nil) { frames, inputStatus in
                reader.next(frames, status: inputStatus)
            }
            if let channel = output.floatChannelData?[0], output.frameLength > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
            }
            if status == .endOfStream || status == .error || output.frameLength == 0 {
                break
            }
        }
        guard !samples.isEmpty else {
            throw EngineError.unreadableAudio
        }
        return AudioSamples(samples: samples)
    }

    private static func monoFormat(_ sampleRate: Double) -> AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
    }

    /// The average of all channels. Nil for an empty buffer.
    fileprivate static func mixdown(_ input: AVAudioPCMBuffer, to mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard input.frameLength > 0, let channels = input.floatChannelData else {
            return nil
        }
        let count = Int(input.format.channelCount)
        guard let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: input.frameLength),
              let mixed = output.floatChannelData?[0] else {
            return nil
        }
        output.frameLength = input.frameLength
        let frames = vDSP_Length(input.frameLength)
        mixed.update(from: channels[0], count: Int(frames))
        for channel in 1..<max(1, count) {
            vDSP_vadd(mixed, 1, channels[channel], 1, mixed, 1, frames)
        }
        if count > 1 {
            var divisor = Float(count)
            vDSP_vsdiv(mixed, 1, &divisor, mixed, 1, frames)
        }
        return output
    }
}

/// Feeds the converter from the file, one block at a time, mixed down to mono. The converter calls its
/// input block synchronously inside `convert`, so nothing here runs concurrently.
private final class FileReader: @unchecked Sendable {
    private let file: AVAudioFile
    private let mono: AVAudioFormat
    private var reachedEnd = false

    init(file: AVAudioFile, mono: AVAudioFormat) {
        self.file = file
        self.mono = mono
    }

    func next(_ frames: AVAudioPacketCount, status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        // Reading at the end of a file throws eofErr, so stop before that. A file cut off in the middle
        // throws too: what was read up to there still counts.
        guard !reachedEnd, file.framePosition < file.length,
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              (try? file.read(into: input, frameCount: frames)) != nil || input.frameLength > 0,
              let mixed = AudioFileLoader.mixdown(input, to: mono) else {
            reachedEnd = true
            status.pointee = .endOfStream
            return nil
        }
        status.pointee = .haveData
        return mixed
    }
}

extension AVAudioFile {
    /// The file's length in seconds; 0 when it holds no audio.
    public var seconds: TimeInterval {
        let rate = processingFormat.sampleRate
        return rate > 0 ? Double(length) / rate : 0
    }

    /// The length of the audio at `url` in seconds, or 0 when it can't be read.
    public static func duration(of url: URL) -> TimeInterval {
        (try? AVAudioFile(forReading: url))?.seconds ?? 0
    }
}
