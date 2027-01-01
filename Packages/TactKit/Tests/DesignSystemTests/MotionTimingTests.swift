import QuartzCore
import SwiftUI
import Testing
@testable import DesignSystem

/// One suite, run in order: two of its tests change how the run plays, which every other one reads.
/// A test that reads a name of `Motion` belongs in here for that reason: tests outside run beside these.
@Suite(.serialized) struct MotionTimingTests {
    /// Each test starts from a plain run, whatever the one before it left.
    init() {
        Motion.Playback.speed = 1
        Motion.Playback.reducedOverride = nil
    }

    /// Every timing as it was when each was written out by hand. A change here is a change to how
    /// Tact moves, so it is made here and in the table on purpose, never in one of them alone.
    @MainActor @Test func everyTimingPlaysAsItAlwaysDid() {
        // Whatever this Mac's own setting is: what moves is animated only without Reduce Motion.
        Motion.Playback.reducedOverride = false
        defer { Motion.Playback.reducedOverride = nil }
        #expect(Motion.hover == Animation.easeOut(duration: 0.12))
        #expect(Motion.unhover == Animation.easeOut(duration: 0.2))
        #expect(Motion.hovering(true) == Motion.hover)
        #expect(Motion.hovering(false) == Motion.unhover)
        #expect(Motion.page == Animation.easeOut(duration: 0.18))
        #expect(Motion.unlock == Animation.easeInOut(duration: 0.4))
        #expect(Motion.selection == Animation.spring(duration: 0.25, bounce: 0))
        #expect(Motion.segment == Animation.snappy(duration: 0.22))
        #expect(Motion.push == Animation.spring(duration: 0.3, bounce: 0))
        #expect(Motion.swap == Animation.easeOut(duration: 0.15))
        #expect(Motion.toggle == Animation.easeOut(duration: 0.15))
        #expect(Motion.row == Animation.easeOut(duration: 0.2))
        #expect(Motion.expand == Animation.easeOut(duration: 0.2))
        #expect(Motion.drag == Animation.easeOut(duration: 0.15))
        #expect(Motion.cycle == Animation.smooth(duration: 0.35))
        #expect(Motion.cards == Motion.cycle)
        #expect(Motion.aside == Animation.easeOut(duration: 0.09))
        #expect(Motion.scroll == Animation.easeInOut(duration: 0.25))
        #expect(Motion.fade == Animation.easeInOut(duration: 0.25))
        #expect(Motion.pause == Animation.easeInOut(duration: 0.3))
        #expect(Motion.press(true) == Animation.easeOut(duration: 0.06))
        #expect(Motion.press(false) == Animation.easeOut(duration: 0.16))
        #expect(Motion.progress == Animation.smooth(duration: 0.3))
        #expect(Motion.lift == Animation.spring(response: 0.3, dampingFraction: 0.75))
        #expect(Motion.menuIn == Animation.easeOut(duration: 0.12))
        #expect(Motion.menuOut == Animation.easeOut(duration: 0.15))
        #expect(Motion.chip == Animation.easeOut(duration: 0.2))
        #expect(Motion.fold == Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.35))
        #expect(Motion.tradeOut == Animation.easeInOut(duration: 0.2))
        #expect(Motion.tradeIn == Animation.easeInOut(duration: 0.2).delay(0.11))
        #expect(Motion.reorder == Animation.spring(duration: 0.42, bounce: 0.18))
        #expect(Motion.waiting == Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true))
        #expect(Motion.drawer == Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.32))
        #expect(Motion.drawerIn == Animation.easeOut(duration: 0.08))
        #expect(Motion.drawerOut == Animation.easeOut(duration: 0.1).delay(0.18))
        #expect(Motion.grip == Animation.easeOut(duration: 0.15))
        #expect(Motion.roll == Animation.easeInOut(duration: 0.3))
        #expect(Motion.line == Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.6))
        #expect(Motion.pillIn == Animation.spring(duration: 0.28, bounce: 0.18))
        #expect(Motion.pillShow == Animation.easeOut(duration: 0.08))
        #expect(Motion.pillSize == Animation.spring(duration: 0.26, bounce: 0))
        // Played by its transition, so it has no name of its own.
        #expect(Motion.Timing.pillPart.animation == Animation.easeOut(duration: 0.12))
        #expect(Motion.pillOut == Animation.easeOut(duration: 0.16))
    }

    /// The test above compares animations, so it only pins something if two that differ compare
    /// as different.
    @Test func animationsThatDifferCompareAsDifferent() {
        #expect(Animation.easeOut(duration: 0.12) != Animation.easeOut(duration: 0.13))
        #expect(Animation.easeOut(duration: 0.2) != Animation.easeInOut(duration: 0.2))
        #expect(Animation.spring(duration: 0.42, bounce: 0) != Animation.spring(duration: 0.42, bounce: 0.18))
        #expect(Animation.easeInOut(duration: 0.9) != Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true))
    }

    @Test func waitsKeepTheirLengths() {
        #expect(Motion.spinnerDelay == .milliseconds(300))
        #expect(Motion.savedFor == .milliseconds(1_200))
        #expect(Motion.cycleSeconds == 0.35)
        #expect(Motion.menuOutSeconds == 0.15)
        #expect(Motion.foldSeconds == 0.35)
        #expect(Motion.scrollSeconds == 0.25)
        #expect(Motion.quiet == .seconds(2))
        #expect(Motion.drawerSeconds == 0.32)
        #expect(Motion.drawerInSeconds == 0.08)
        #expect(Motion.pillOutSeconds == 0.16)
        #expect(Motion.waitingSeconds == 0.9)
        #expect(Motion.Wait.allCases.map(\.name) == ["spinnerDelay", "savedFor", "quiet"])
    }

    /// The popover's panel is faded by AppKit, which takes the same curve in its own form.
    @Test func menuOutHasTheSameCurveForCoreAnimation() throws {
        let ours = try #require(Motion.menuOutCurve)
        let system = CAMediaTimingFunction(name: .easeOut)
        for index in 0..<4 {
            var mine: [Float] = [0, 0]
            var theirs: [Float] = [0, 0]
            ours.getControlPoint(at: index, values: &mine)
            system.getControlPoint(at: index, values: &theirs)
            #expect(mine == theirs)
        }
        let fold = try #require(Motion.Curve.cubic(0.3, 0, 0.2, 1).mediaTimingFunction)
        var second: [Float] = [0, 0]
        fold.getControlPoint(at: 2, values: &second)
        #expect(second == [0.2, 1])
        // A spring has no curve of this kind.
        #expect(Motion.Curve.spring(bounce: 0).mediaTimingFunction == nil)
    }

    @Test func everyRowIsATiming() {
        #expect(Motion.Timing.allCases.allSatisfy { $0.seconds > 0 })
        #expect(Motion.Timing.fold.name == "fold")
        // The one motion that repeats.
        #expect(Motion.Timing.allCases.filter(\.repeats) == [.waiting])
    }

    /// A slower run plays the same curve or spring over a longer time.
    @Test func slowerRunStretchesEveryRow() {
        for row in Motion.Timing.allCases {
            #expect(row.made(at: 0.5) != row.made(at: 1))
            #expect(row.length(at: 0.5) == row.seconds * 2)
        }
        let fold = Motion.Timing.fold
        #expect(fold.made(at: 0.25) == Animation.timingCurve(0.3, 0, 0.2, 1, duration: 1.4))
        #expect(Motion.Timing.push.made(at: 0.5) == Animation.spring(duration: 0.6, bounce: 0))
        // What it waits for before it starts gets longer with it.
        #expect(Motion.Timing.tradeIn.made(at: 0.5) == Animation.easeInOut(duration: 0.4).delay(0.22))
        #expect(Motion.Timing.waiting.made(at: 0.5) == Animation.easeInOut(duration: 1.8).repeatForever(autoreverses: true))
        #expect(fold.length(at: 0.25) == 1.4)
        #expect(Motion.Wait.savedFor.length(at: 0.25) == .milliseconds(4_800))
        #expect(Motion.Wait.savedFor.length(at: 2) == .milliseconds(600))
        // Real time, not motion.
        #expect(Motion.Wait.spinnerDelay.length(at: 0.25) == .milliseconds(300))
    }

    @Test func launchValueSetsTheSpeed() {
        #expect(Motion.Playback.launchSpeed("0.25") == 0.25)
        #expect(Motion.Playback.launchSpeed("1") == 1)
        #expect(Motion.Playback.launchSpeed("2") == 2)
        // Not a speed: full speed.
        #expect(Motion.Playback.launchSpeed("") == 1)
        #expect(Motion.Playback.launchSpeed("slow") == 1)
        #expect(Motion.Playback.launchSpeed("0,25") == 1)
        #expect(Motion.Playback.launchSpeed("0") == 1)
        #expect(Motion.Playback.launchSpeed("-2") == 1)
        #expect(Motion.Playback.launchSpeed("nan") == 1)
        #expect(Motion.Playback.launchSpeed("inf") == 1)
        // Out of range: the nearest end.
        #expect(Motion.Playback.launchSpeed("0.001") == 0.05)
        #expect(Motion.Playback.launchSpeed("100") == 4)
    }

    /// The names are written out here as a QA run types them.
    @Test func launchValuesAreTakenFromTheEnvironment() {
        defer {
            Motion.Playback.speed = 1
            Motion.Playback.reducedOverride = nil
        }
        #expect(!Motion.Playback.takeLaunchValues(from: ["HOME": "/tmp"]))
        #expect(Motion.Playback.speed == 1)
        #expect(Motion.Playback.reducedOverride == nil)

        #expect(Motion.Playback.takeLaunchValues(from: ["TACT_MOTION_SPEED": "0.25"]))
        #expect(Motion.Playback.speed == 0.25)
        #expect(Motion.Playback.reducedOverride == nil)

        #expect(Motion.Playback.takeLaunchValues(from: ["TACT_REDUCE_MOTION": "1"]))
        #expect(Motion.Playback.reducedOverride == true)
        // The speed was not given this time, so it stays.
        #expect(Motion.Playback.speed == 0.25)
    }

    /// Reduce Motion can only be asked for. Anything else leaves it to the system, and is still
    /// reported as given, so the app's log shows a value that did nothing.
    @Test func launchValueOnlySwitchesReduceMotionOn() {
        defer { Motion.Playback.reducedOverride = nil }
        for value in ["0", "yes", "true", ""] {
            #expect(Motion.Playback.takeLaunchValues(from: ["TACT_REDUCE_MOTION": value]))
            #expect(Motion.Playback.reducedOverride == nil)
        }
    }

    @MainActor @Test func runSpeedReachesEveryTimingAndWait() {
        #expect(Motion.Playback.speed == 1)
        Motion.Playback.speed = 0.25
        Motion.Playback.reducedOverride = false
        defer {
            Motion.Playback.speed = 1
            Motion.Playback.reducedOverride = nil
        }
        #expect(Motion.row == Animation.easeOut(duration: 0.8))
        #expect(Motion.expand == Animation.easeOut(duration: 0.8))
        #expect(Motion.press(true) == Animation.easeOut(duration: 0.24))
        #expect(Motion.foldSeconds == 1.4)
        #expect(Motion.cycleSeconds == 1.4)
        #expect(Motion.menuOutSeconds == 0.6)
        #expect(Motion.scrollSeconds == 1)
        #expect(Motion.savedFor == .milliseconds(4_800))
        // Real time, not motion.
        #expect(Motion.spinnerDelay == .milliseconds(300))
    }

    @Test func speedStaysWithinWhatARunCanPlay() {
        defer { Motion.Playback.speed = 1 }
        Motion.Playback.speed = 100
        #expect(Motion.Playback.speed == 4)
        Motion.Playback.speed = 0
        #expect(Motion.Playback.speed == 0.05)
        Motion.Playback.speed = -3
        #expect(Motion.Playback.speed == 0.05)
        Motion.Playback.speed = .nan
        #expect(Motion.Playback.speed == 1)
    }

    /// With Reduce Motion nothing slides, grows or moves: what would is not animated at all, and what
    /// opened fades in by its own transition.
    @MainActor @Test func reduceMotionTakesEveryMovement() {
        Motion.Playback.reducedOverride = true
        defer { Motion.Playback.reducedOverride = nil }
        let movements = [Motion.toggle, Motion.row, Motion.expand, Motion.drag, Motion.cards, Motion.aside,
                         Motion.scroll, Motion.lift, Motion.fold, Motion.reorder, Motion.drawer, Motion.grip, Motion.roll,
                         Motion.pillIn, Motion.pillSize]
        #expect(movements.allSatisfy { $0 == nil })
        // The table knows which rows these are.
        #expect(Motion.Timing.allCases.filter(\.moves) == [
            .toggle, .row, .expand, .drag, .aside, .scroll, .lift, .fold, .reorder, .drawer, .grip, .roll,
            .pillIn, .pillSize,
        ])
        #expect(Motion.Timing.allCases.filter(\.moves).allSatisfy { $0.movement == nil })
        // The rest still plays: a fade or a color is not a movement.
        #expect(Motion.swap == Animation.easeOut(duration: 0.15))
        #expect(Motion.page == Animation.easeOut(duration: 0.18))
        #expect(Motion.fade == Animation.easeInOut(duration: 0.25))
        // A wait keeps its length, so what follows a movement still comes when it did.
        #expect(Motion.foldSeconds == 0.35)
        Motion.Playback.reducedOverride = false
        #expect(Motion.row == Animation.easeOut(duration: 0.2))
        #expect(Motion.fold == Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.35))
    }

    @MainActor @Test func overrideAnswersInPlaceOfTheSystem() {
        #expect(Motion.Playback.reducedOverride == nil)
        Motion.Playback.reducedOverride = true
        defer { Motion.Playback.reducedOverride = nil }
        #expect(EnvironmentValues().reducesMotion)
        #expect(Motion.Playback.isReduced)
        Motion.Playback.reducedOverride = false
        #expect(!EnvironmentValues().reducesMotion)
        #expect(!Motion.Playback.isReduced)
    }
}
