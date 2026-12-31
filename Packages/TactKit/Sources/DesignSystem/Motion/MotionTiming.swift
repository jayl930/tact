import QuartzCore
import SwiftUI

extension Motion {
    /// The timing table: every animation Tact plays, with how long it takes and its curve. The motion
    /// gallery and the tests list these same rows, so what they show is what the app plays.
    ///
    /// A new timing is a case here and its line in `spec`, which the compiler then asks for, and a
    /// name in `Motion`, where what it is for is written.
    public enum Timing: String, CaseIterable, Sendable {
        case hover, unhover, page, unlock, selection, segment, push, swap, toggle, row, expand, drag, cycle, aside, scroll
        case fade, pause, pressDown, pressUp, progress, lift, menuIn, menuOut, chip, fold, tradeOut, tradeIn, reorder, waiting
        case drawer, drawerIn, drawerOut, grip, roll, line, pillIn, pillShow, pillSize, pillPart, pillOut

        private var spec: TimingSpec {
            switch self {
            case .hover: TimingSpec(0.12, .easeOut)
            case .unhover: TimingSpec(0.2, .easeOut)
            case .page: TimingSpec(0.18, .easeOut)
            case .unlock: TimingSpec(0.4, .easeInOut)
            case .selection: TimingSpec(0.25, .spring(bounce: 0))
            case .segment: TimingSpec(0.22, .snappy)
            case .push: TimingSpec(0.3, .spring(bounce: 0))
            case .swap: TimingSpec(0.15, .easeOut)
            case .toggle: TimingSpec(0.15, .easeOut, moves: true)
            case .row: TimingSpec(0.2, .easeOut, moves: true)
            case .expand: TimingSpec(0.2, .easeOut, moves: true)
            case .drag: TimingSpec(0.15, .easeOut, moves: true)
            case .cycle: TimingSpec(0.35, .smooth)
            case .aside: TimingSpec(0.09, .easeOut, moves: true)
            case .scroll: TimingSpec(0.25, .easeInOut, moves: true)
            case .fade: TimingSpec(0.25, .easeInOut)
            case .pause: TimingSpec(0.3, .easeInOut)
            case .pressDown: TimingSpec(0.06, .easeOut)
            case .pressUp: TimingSpec(0.16, .easeOut)
            case .progress: TimingSpec(0.3, .smooth)
            case .lift: TimingSpec(0.3, .damped(0.75), moves: true)
            case .menuIn: TimingSpec(0.12, .easeOut)
            case .menuOut: TimingSpec(0.15, .easeOut)
            case .chip: TimingSpec(0.2, .easeOut)
            case .fold: TimingSpec(0.35, .cubic(0.3, 0, 0.2, 1), moves: true)
            case .tradeOut: TimingSpec(0.2, .easeInOut)
            case .tradeIn: TimingSpec(0.2, .easeInOut, after: 0.11)
            case .reorder: TimingSpec(0.42, .spring(bounce: 0.18), moves: true)
            case .waiting: TimingSpec(0.9, .easeInOut, repeats: true)
            case .drawer: TimingSpec(0.32, .cubic(0.2, 0.8, 0.2, 1), moves: true)
            case .drawerIn: TimingSpec(0.08, .easeOut)
            case .drawerOut: TimingSpec(0.1, .easeOut, after: 0.18)
            case .grip: TimingSpec(0.15, .easeOut, moves: true)
            case .roll: TimingSpec(0.3, .easeInOut, moves: true)
            case .line: TimingSpec(0.6, .cubic(0.25, 0.1, 0.25, 1))
            case .pillIn: TimingSpec(0.28, .spring(bounce: 0.18), moves: true)
            case .pillShow: TimingSpec(0.08, .easeOut)
            case .pillSize: TimingSpec(0.26, .spring(bounce: 0), moves: true)
            case .pillPart: TimingSpec(0.12, .easeOut)
            case .pillOut: TimingSpec(0.16, .easeOut)
            }
        }

        /// The row's name, as `Motion` spells it.
        public var name: String { rawValue }
        /// At full speed. A curve takes exactly this long. A spring is given this long and comes to rest
        /// a little after it, so code that waits for a movement to end waits for a curve, never a spring.
        public var seconds: Double { spec.seconds }
        public var curve: Curve { spec.curve }
        /// How long it waits before it starts, at full speed. Not counted in `seconds`.
        public var delay: Double { spec.delay }
        /// Whether it runs there and back, again and again.
        public var repeats: Bool { spec.repeats }
        /// Whether it slides, grows or moves something, which Reduce Motion stops. A row that only
        /// fades or changes a color does not.
        public var moves: Bool { spec.moves }

        /// The animation that plays it, at this run's speed.
        public var animation: Animation { made(at: Playback.speed) }
        /// The same for a row that moves. With Reduce Motion there is none, so what would have moved is
        /// in its new place at once.
        @MainActor public var movement: Animation? {
            assert(moves, "\(name) does not move: ask for its animation")
            return Playback.isReduced ? nil : animation
        }
        /// How long it takes at this run's speed, for code that waits for it outside SwiftUI.
        var playedSeconds: TimeInterval { length(at: Playback.speed) }

        /// Every row's animation at full speed, built once, so asking for a timing there never makes
        /// a new one.
        private static let fullSpeed: [Timing: Animation] = Dictionary(
            uniqueKeysWithValues: allCases.map { ($0, $0.build(at: 1)) }
        )

        func made(at speed: Double) -> Animation {
            if speed == 1, let built = Self.fullSpeed[self] {
                return built
            }
            return build(at: speed)
        }

        func length(at speed: Double) -> TimeInterval {
            seconds / speed
        }

        /// A slower run plays the same curve or spring over a longer time, so what it plays is still a
        /// plain curve or spring, as at full speed.
        private func build(at speed: Double) -> Animation {
            let started = curve.animation(length(at: speed))
            let once = delay > 0 ? started.delay(delay / speed) : started
            return repeats ? once.repeatForever(autoreverses: true) : once
        }
    }

    /// How a movement gets from its start to its end.
    public enum Curve: Hashable, Sendable {
        /// Fast at first, slowing to a stop.
        case easeOut
        /// Slow, fast, slow.
        case easeInOut
        /// A cubic curve, by its two control points.
        case cubic(Double, Double, Double, Double)
        /// A spring that settles in the row's seconds. With bounce 0 it never overshoots.
        case spring(bounce: Double)
        /// The system's snappy spring: a quick settle with hardly any bounce.
        case snappy
        /// The system's smooth spring: no bounce.
        case smooth
        /// A spring by how fast it answers (the row's seconds) and how strongly it is damped.
        case damped(Double)

        func animation(_ seconds: Double) -> Animation {
            switch self {
            case .easeOut: .easeOut(duration: seconds)
            case .easeInOut: .easeInOut(duration: seconds)
            case let .cubic(startX, startY, endX, endY): .timingCurve(startX, startY, endX, endY, duration: seconds)
            case let .spring(bounce): .spring(duration: seconds, bounce: bounce)
            case .snappy: .snappy(duration: seconds)
            case .smooth: .smooth(duration: seconds)
            case let .damped(fraction): .spring(response: seconds, dampingFraction: fraction)
            }
        }

        /// The same curve for Core Animation, for a fade AppKit plays. A spring has none there.
        var mediaTimingFunction: CAMediaTimingFunction? {
            switch self {
            case .easeOut: CAMediaTimingFunction(name: .easeOut)
            case .easeInOut: CAMediaTimingFunction(name: .easeInEaseOut)
            case let .cubic(startX, startY, endX, endY):
                CAMediaTimingFunction(controlPoints: Float(startX), Float(startY), Float(endX), Float(endY))
            case .spring, .snappy, .smooth, .damped: nil
            }
        }
    }

    /// A time that is waited out, not played: how long something stays, or how long work may take
    /// before Tact shows that it is working.
    public enum Wait: String, CaseIterable, Sendable {
        case spinnerDelay, savedFor, quiet

        public var name: String { rawValue }

        /// At full speed.
        public var seconds: Double {
            switch self {
            case .spinnerDelay: 0.3
            case .savedFor: 1.2
            case .quiet: 2
            }
        }

        /// Whether a slower run makes it longer. A wait that belongs to what is shown does, like the
        /// motion around it; one that measures real work does not.
        public var stretches: Bool {
            switch self {
            case .spinnerDelay, .quiet: false
            case .savedFor: true
            }
        }

        /// How long to wait in this run.
        public var duration: Duration { length(at: Playback.speed) }

        /// To the millisecond, so 0.3 s is 300 ms and not a hair under it.
        func length(at speed: Double) -> Duration {
            .milliseconds(Int((seconds / (stretches ? speed : 1) * 1_000).rounded()))
        }
    }
}

/// One row of the timing table.
private struct TimingSpec {
    let seconds: Double
    let curve: Motion.Curve
    let moves: Bool
    let repeats: Bool
    let delay: Double

    init(_ seconds: Double, _ curve: Motion.Curve, after delay: Double = 0, moves: Bool = false, repeats: Bool = false) {
        self.seconds = seconds
        self.curve = curve
        self.moves = moves
        self.repeats = repeats
        self.delay = delay
    }
}
