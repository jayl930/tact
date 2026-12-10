import AVFoundation

/// Decodes any audio file AVFoundation can read into 16 kHz mono floats.
public struct AudioFileLoader: AudioLoading {
    public init() {}

    public func load(path: String) throws -> AudioSamples {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)), file.length > 0 else {
            throw EngineError.unreadableAudio
        }
        guard let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioSamples.sampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: file.processingFormat, to: target) else {
            throw EngineError.failed("Unsupported audio format: \(path)")
        }

        let chunk: AVAudioFrameCount = 65_536
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(file.length) * AudioSamples.sampleRate / file.processingFormat.sampleRate))
        var reachedEnd = false

        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: chunk) else {
                break
            }
            var readError: (any Error)?
            let status = converter.convert(to: output, error: nil) { frames, inputStatus in
                // Reading at the end of a file throws eofErr, so stop before that.
                if reachedEnd || file.framePosition >= file.length {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try file.read(into: input, frameCount: frames)
                } catch {
                    readError = error
                }
                if input.frameLength == 0 {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return input
            }
            if let readError {
                throw readError
            }
            if let channel = output.floatChannelData?[0], output.frameLength > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
            }
            if status == .endOfStream || status == .error || output.frameLength == 0 {
                break
            }
        }
        return AudioSamples(samples: samples)
    }
}
