import Foundation
import Observation
import os
import TactCore

/// Presentation Mode: while it is on, the menu bar hides for as long as Tact records.
/// Turning it on only arms it; Record hides the menu bar and Stop brings it back.
@MainActor
@Observable
final class PresentationMode {
    private(set) var isOn: Bool
    @ObservationIgnored private var recording = false
    @ObservationIgnored private let setting = SystemMenuBarSetting()
    @ObservationIgnored private let hider: MenuBarHider
    /// One change at a time and in order, so a quick Record and Stop can't end up hidden.
    @ObservationIgnored private let work = DispatchQueue(label: "Kryptic.Tact.PresentationMode", qos: .userInitiated)
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "PresentationMode")

    init() {
        isOn = UserDefaults.standard.bool(forKey: "presentationMode")
        hider = MenuBarHider(setting: setting)
    }

    func toggle() {
        set(!isOn)
        if isOn && !recording {
            // macOS asks for permission on first use. Ask now, not in the middle of a demo.
            run { [setting] in _ = try setting.autohides() }
        } else {
            apply()
        }
    }

    func recordingChanged(_ active: Bool) {
        recording = active
        apply()
    }

    /// Puts the menu bar back after a crash or force quit.
    func restoreAfterCrash() {
        run { [hider] in try hider.restore() }
    }

    /// Waits for the menu bar to be put back before Tact quits.
    func restoreBeforeQuit() {
        work.sync { [hider, logger] in
            do {
                try hider.restore()
            } catch {
                logger.error("Could not restore the menu bar: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func set(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: "presentationMode")
    }

    private func apply() {
        if isOn && recording {
            run { [hider] in try hider.hide() }
        } else {
            run { [hider] in try hider.restore() }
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
        set(false)
        Notifier.post(
            title: tr("Presentation Mode is off", "발표 모드가 꺼졌습니다"),
            body: tr("Tact couldn't change the menu bar. Allow System Events for Tact in System Settings › Privacy & Security › Automation.",
                     "메뉴 막대를 바꾸지 못했습니다. 시스템 설정 › 개인정보 보호 및 보안 › 자동화에서 Tact의 System Events를 허용해 주세요.")
        )
    }
}
