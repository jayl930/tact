import Observation
import Sparkle

/// Looks for new versions with Sparkle. Sparkle opens its window behind the other apps when it finds
/// one by itself, because Tact lives in the menu bar, so it went unseen. The app shows a sign instead,
/// and Sparkle's window opens in front when that is clicked.
@MainActor @Observable
final class Updates: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    /// A newer version is out, and it was not skipped.
    private(set) var isAvailable = false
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
        isAvailable = true
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        isAvailable = false
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip {
            isAvailable = false
        }
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {}
}
