import DesignSystem
import Observation
import Sparkle
import SwiftUI

/// Looks for new versions with Sparkle. Sparkle opens its window behind the other apps when it finds
/// one by itself, because Tact lives in the menu bar, so it went unseen. The app shows a sign instead,
/// and Sparkle's window opens in front when that is clicked.
@MainActor @Observable
final class Updates: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    /// The newer version that is out, unless it was skipped.
    private(set) var version: String?
    var isAvailable: Bool { version != nil }
    @ObservationIgnored private var sparkle: SPUStandardUpdaterController?

    func start() {
        let sparkle = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.sparkle = sparkle
        // Tact has no switch for this, so a Mac where it was ever turned off would never hear of an update.
        if !sparkle.updater.automaticallyChecksForUpdates {
            sparkle.updater.automaticallyChecksForUpdates = true
        }
    }

    /// Looks now, or brings up the update already found.
    func check() {
        sparkle?.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        version = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        version = nil
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip {
            version = nil
        }
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {}
}

/// A small dot while an update is out. It takes no space, so nothing moves when it comes or goes.
struct UpdateDot: View {
    @Environment(Updates.self) private var updates

    var body: some View {
        ZStack {
            if updates.isAvailable {
                Circle().fill(Palette.text).frame(width: 5, height: 5)
                    .accessibilityLabel(tr("Update available", "업데이트 있음"))
                    .transition(Motion.reveal)
            }
        }
        .animation(Motion.row, value: updates.isAvailable)
        .allowsHitTesting(false)
    }
}

extension View {
    /// The dot right after a row's name, on the way to the update.
    func updateDot(_ shown: Bool) -> some View {
        overlay(alignment: .trailing) {
            if shown {
                UpdateDot().offset(x: 11)
            }
        }
    }
}
