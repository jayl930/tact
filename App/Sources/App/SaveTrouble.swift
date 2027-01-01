import AppKit
import os

/// Says that a change couldn't be written to the library, as on a full disk: what was typed or picked isn't kept.
@MainActor
enum SaveTrouble {
    private static let logger = Logger(subsystem: "Kryptic.Tact", category: "Library")
    private static var isTelling = false

    /// Makes a change, and tells when it couldn't be saved: nil then.
    @discardableResult
    static func telling<Value>(_ change: () throws -> Value) -> Value? {
        do {
            return try change()
        } catch {
            tell(error)
            return nil
        }
    }

    /// A turn later, once the click or the update that wanted the change is over. Several that fail together, or
    /// while it is being read, are told once.
    static func tell(_ error: any Error) {
        logger.error("Could not save a change: \(error.localizedDescription, privacy: .public)")
        guard !isTelling else {
            return
        }
        isTelling = true
        // Not through the main queue: everything else on it, a recording's watch too, would wait for the answer.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = tr("Couldn't save", "저장하지 못했어요")
                alert.informativeText = tr("Check your free space and try again.", "저장 공간을 확인한 뒤 다시 시도해 주세요.")
                // macOS's own button is in the Mac's language.
                alert.addButton(withTitle: tr("OK", "확인"))
                alert.runModal()
                isTelling = false
            }
        }
        // Asked for as the run loop goes to sleep, it would only come with the next event.
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
