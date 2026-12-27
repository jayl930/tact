import Foundation
import os
import TactCore

/// Presentation Mode: while it is on, the menu bar hides for as long as Tact records.
/// Turning it on only arms it; Record hides the menu bar and Stop brings it back. Whether it is on is
/// each meeting's own, see `MeetingSwitches`.
@MainActor
final class PresentationMode {
    /// The menu bar couldn't be changed for this meeting (nil: a new one), so its switch goes off.
    var onFailure: ((Meeting.ID?) -> Void)?
    /// The meeting of the last change.
    private var meetingID: Meeting.ID?
    /// Hiding was asked for since launch, so it may still be on its way.
    private var mayHide = false
    /// While a failure is told, the switch going off tries nothing again.
    private var isTelling = false
    private let setting = SystemMenuBarSetting()
    private let hider: MenuBarHider
    /// One change at a time and in order, so a quick Record and Stop can't end up hidden.
    private let work = DispatchQueue(label: "Kryptic.Tact.PresentationMode", qos: .userInitiated)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "PresentationMode")

    init() {
        hider = MenuBarHider(setting: setting)
    }

    /// Hides the menu bar for the recording of a meeting, or puts it back.
    func apply(hides: Bool, for meetingID: Meeting.ID?) {
        guard !isTelling else {
            return
        }
        self.meetingID = meetingID
        if hides {
            mayHide = true
            run { [hider] in try hider.hide() }
        } else {
            run { [hider] in try hider.restore() }
        }
    }

    /// macOS asks for permission on first use. Ask when the switch is turned on, not in the middle of a demo.
    func askPermission(for meetingID: Meeting.ID?) {
        self.meetingID = meetingID
        run { [setting] in _ = try setting.autohides() }
    }

    /// Puts the menu bar back after a crash or force quit.
    func restoreAfterCrash() {
        run { [hider] in try hider.restore() }
    }

    /// Waits for the menu bar to be put back before Tact quits. With nothing to put back it doesn't wait:
    /// macOS may still be asking for permission.
    func restoreBeforeQuit() {
        guard mayHide || hider.isHiding else {
            return
        }
        work.sync { [hider, logger] in
            do {
                try hider.restore()
            } catch {
                logger.error("Could not restore the menu bar: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func run(_ change: @escaping @Sendable () throws -> Void) {
        work.async { [weak self] in
            do {
                try change()
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.failed(message) }
            }
        }
    }

    private func failed(_ message: String) {
        logger.error("Could not change the menu bar: \(message, privacy: .public)")
        isTelling = true
        onFailure?(meetingID)
        isTelling = false
        Notifier.post(
            title: tr("Presentation Mode is off", "발표 모드가 꺼졌어요"),
            body: tr("Tact couldn't change the menu bar. Allow System Events for Tact in System Settings › Privacy & Security › Automation.",
                     "메뉴 막대를 변경하지 못했어요. 시스템 설정 › 개인정보 보호 및 보안 › 자동화에서 Tact의 System Events를 허용해 주세요.")
        )
    }
}
