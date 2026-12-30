import AVFoundation

/// Hands the nodes the stretches that play, one after another without a gap. A node goes from one to the next
/// on the sample, which a seek, made when somebody notices that a stretch is over, can't.
///
/// It reads them itself, in short pieces and a little ahead: every start and end is faded, or it would be
/// heard as a click, and hundreds of stretches would take too long to read before the first is heard. Only
/// used on one queue, like the nodes.
final class StretchFeed {
    /// A track's node, and its file, opened for this alone: the node may still be reading one of its own.
    struct Track {
        let file: AVAudioFile
        let node: AVAudioPlayerNode
    }

    /// Seconds of a piece at most.
    static let piece = 2.0
    /// Seconds a stretch takes to come up and to go down again.
    static let fade = 0.005

    private let tracks: [Track]
    private let stretches: PlayStretches
    private let fade: Double
    /// Told on a queue of the node's own when it has taken a piece in, with the seconds until that piece's end.
    private let taken: @Sendable (Double) -> Void
    /// The stretch the next piece is in.
    private var index = 0
    /// Seconds handed over.
    private(set) var given = 0.0

    init(tracks: [Track], stretches: PlayStretches, fade: Double = StretchFeed.fade, taken: @escaping @Sendable (Double) -> Void) {
        self.tracks = tracks
        self.stretches = stretches
        self.fade = fade
        self.taken = taken
    }

    /// Hands over what plays in the first `seconds`, as far as it hasn't yet.
    func fill(upTo seconds: Double) {
        while given < seconds, stretches.all.indices.contains(index) {
            let stretch = stretches.all[index]
            let last = index + 1 < stretches.all.count ? stretches.all[index + 1].before : stretches.total
            let end = min(given + Self.piece, last)
            for (number, track) in tracks.enumerated() {
                guard let buffer = read(track.file, stretch: stretch, until: last, from: given, to: end) else {
                    continue
                }
                // The tracks play together, so one of them is enough to tell.
                let taken = number == 0 ? self.taken : nil
                track.node.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { _ in taken?(end) }
            }
            given = end
            if end >= last {
                index += 1
            }
        }
    }

    /// The samples of a stretch from `from` to `to`, in seconds played. They are counted from the start of
    /// playback, not of the piece, so rounding never adds up and the tracks stay together. Where a file has
    /// none, as at the end of a shorter track, there is silence, so nothing after it moves up.
    private func read(_ file: AVAudioFile, stretch: PlayStretches.Stretch, until last: Double, from: Double,
                      to: Double) -> AVAudioPCMBuffer? {
        let rate = file.processingFormat.sampleRate
        func frame(_ seconds: Double) -> Int { Int((seconds * rate).rounded()) }
        let start = frame(stretch.before)
        let (first, count) = (frame(from) - start, frame(to) - frame(from))
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              let channels = buffer.floatChannelData else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(count)
        let got = fill(channels, count: count, from: file, at: frame(stretch.place.lowerBound) + first)
        let length = frame(last) - start
        let slope = fade * rate
        for channel in 0..<Int(file.processingFormat.channelCount) {
            let samples = channels[channel]
            for silent in got..<count {
                samples[silent] = 0
            }
            guard slope > 0 else {
                continue
            }
            // Only near the stretch's start and end: the rest of it stays as it is.
            for index in 0..<count {
                let edge = min(first + index, length - 1 - first - index)
                if Double(edge) < slope {
                    samples[index] *= Float(0.5 - 0.5 * cos(.pi * (Double(max(0, edge)) + 0.5) / slope))
                }
            }
        }
        return buffer
    }

    /// Reads frames from `place` on, and tells how many there were. A file gives fewer at once than it is
    /// asked for, up to a thousand here, so it is asked until it has no more.
    private func fill(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, from file: AVAudioFile, at place: Int) -> Int {
        guard place < file.length,
              let part = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              let samples = part.floatChannelData else {
            return 0
        }
        file.framePosition = AVAudioFramePosition(place)
        var got = 0
        while got < count, (try? file.read(into: part, frameCount: AVAudioFrameCount(count - got))) != nil, part.frameLength > 0 {
            for channel in 0..<Int(file.processingFormat.channelCount) {
                (channels[channel] + got).update(from: samples[channel], count: Int(part.frameLength))
            }
            got += Int(part.frameLength)
        }
        return got
    }
}
