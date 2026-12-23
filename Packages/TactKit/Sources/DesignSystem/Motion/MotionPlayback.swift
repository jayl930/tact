import AppKit
import SwiftUI
import Synchronization

extension Motion {
    /// How motion plays in this run of the app: how fast, and whether it is reduced to fades.
    ///
    /// The app plays at full speed and follows the system's Reduce Motion. A QA run can start it
    /// otherwise with two environment values, which is how a build is compared frame by frame:
    /// `TACT_MOTION_SPEED=0.25` plays every movement at a quarter of its speed, and
    /// `TACT_REDUCE_MOTION=1` plays it as with Reduce Motion on. The app hands its environment to
    /// `takeLaunchValues` as it starts. The motion gallery sets the same two values from its controls.
    ///
    /// The Reduce Motion value here switches Tact's own code. What SwiftUI and AppKit reduce by
    /// themselves still follows the Mac's setting, so a check with the real setting stays worth making.
    public enum Playback {
        private static let state = Mutex(PlaybackState())

        static let speedKey = "TACT_MOTION_SPEED"
        static let reducedKey = "TACT_REDUCE_MOTION"
        /// The slowest and fastest a run can play.
        static let speeds = 0.05...4.0

        /// 1 is full speed, 0.25 a quarter of it, kept within what a run can play. A view that already
        /// asked for a timing keeps the speed it got: draw it again after a change, as the gallery does.
        public static var speed: Double {
            get { state.withLock { $0.speed } }
            set { state.withLock { $0.speed = within(newValue) } }
        }

        /// An answer in place of the system's Reduce Motion, or nil to follow the system. A view that
        /// already read `\.reducesMotion` keeps the answer it got: draw it again after a change.
        public static var reducedOverride: Bool? {
            get { state.withLock { $0.reduced } }
            set { state.withLock { $0.reduced = newValue } }
        }

        /// Whether motion is reduced now: the override, or else the Mac's setting, asked each time.
        /// For AppKit code and for `Motion`'s own names. A view that has to be drawn again when the
        /// setting changes reads `\.reducesMotion`.
        @MainActor public static var isReduced: Bool {
            reducedOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }

        /// Takes the two launch values from a run's environment, as the app starts and before any
        /// view is drawn. True when either was given, so the app can log how this run plays.
        @discardableResult
        public static func takeLaunchValues(from environment: [String: String]) -> Bool {
            let asked = environment[speedKey]
            if let asked {
                speed = launchSpeed(asked)
            }
            // Only ever on: a value left behind must not switch motion on for someone who has it off.
            let reduces = environment[reducedKey]
            if reduces == "1" {
                reducedOverride = true
            }
            return asked != nil || reduces != nil
        }

        /// The speed a launch value asks for. Anything that is not a number above 0 is full speed.
        static func launchSpeed(_ text: String) -> Double {
            guard let value = Double(text), value.isFinite, value > 0 else {
                return 1
            }
            return within(value)
        }

        private static func within(_ speed: Double) -> Double {
            guard !speed.isNaN else {
                return 1
            }
            return min(max(speed, speeds.lowerBound), speeds.upperBound)
        }
    }
}

/// What `Motion.Playback` keeps for the run.
private struct PlaybackState {
    var speed = 1.0
    var reduced: Bool?
}

extension EnvironmentValues {
    /// Whether motion is reduced to fades. A view reads this and never `accessibilityReduceMotion`, so
    /// that a QA run and the motion gallery can switch it.
    public var reducesMotion: Bool {
        Motion.Playback.reducedOverride ?? accessibilityReduceMotion
    }
}
