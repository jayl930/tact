import AVFoundation

/// A mono float copy of a captured buffer plus the host time of its first sample.
/// Made on the capture thread, then handed to a writer queue.
public struct AudioChunk: @unchecked Sendable {
    public let buffer: AVAudioPCMBuffer
    public let hostSeconds: Double

    /// Copies channel 0, or the average of all channels when `mixdown` is true.
    public init?(copying source: AVAudioPCMBuffer, hostSeconds: Double, mixdown: Bool) {
        let frames = Int(source.frameLength)
        guard frames > 0,
              let channels = source.floatChannelData,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: source.format.sampleRate,
                  channels: 1,
                  interleaved: false
              ),
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = copy.floatChannelData?[0] else {
            return nil
        }
        let count = Int(source.format.channelCount)
        if mixdown, count > 1, !source.format.isInterleaved {
            let scale = 1 / Float(count)
            for i in 0..<frames {
                var sum: Float = 0
                for channel in 0..<count {
                    sum += channels[channel][i]
                }
                out[i] = sum * scale
            }
        } else {
            out.update(from: channels[0], count: frames)
        }
        copy.frameLength = AVAudioFrameCount(frames)
        self.buffer = copy
        self.hostSeconds = hostSeconds
    }

    /// Peak absolute sample, for silence detection.
    public var peak: Float { buffer.peak }
}

extension AVAudioPCMBuffer {
    /// Peak absolute sample of the first channel.
    var peak: Float {
        guard let data = floatChannelData?[0] else {
            return 0
        }
        var peak: Float = 0
        for i in 0..<Int(frameLength) {
            peak = max(peak, abs(data[i]))
        }
        return peak
    }
}

public enum HostClock {
    public static func seconds(_ hostTime: UInt64) -> Double {
        AVAudioTime.seconds(forHostTime: hostTime)
    }

    public static var now: Double {
        AVAudioTime.seconds(forHostTime: mach_absolute_time())
    }

    /// How long the Mac has slept since it started up, in seconds. `now` stands still meanwhile.
    public static var asleep: Double {
        // Read first: the other one, which goes on in sleep, is then never behind it.
        let awake = mach_absolute_time()
        return AVAudioTime.seconds(forHostTime: mach_continuous_time() - awake)
    }
}
