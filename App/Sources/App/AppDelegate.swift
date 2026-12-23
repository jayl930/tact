import AppKit
import os
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItemController?
    private var window: MainWindowController?
    private var hotkey: Hotkey?
    /// The main window's page. The File menu names what ⌘N makes on it.
    let navigation = Navigation()
    private let updates = Updates()
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "App")

    func applicationWillFinishLaunching(_ notification: Notification) {
        // MenuLanguage puts Enter Full Screen in the View menu itself: AppKit finds that menu by its
        // name in the launch language, so after a language switch it put the item under Window, or nowhere.
        UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])
        // macOS adds "Start Dictation…" to Edit. In an app that turns speech into text it reads as one
        // of Tact's own features, which it is not.
        UserDefaults.standard.set(true, forKey: "NSDisabledDictationMenuItem")
        // Info.plist starts Tact without a Dock icon, so one that is hidden never flashes by at launch.
        if AppSettings.showsInDock() {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = Self.openedAtLogin
        let model: AppModel
        do {
            model = try AppModel()
        } catch {
            logger.fault("Could not open the library: \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert(error: error)
            alert.messageText = tr("Tact couldn't open its library.", "Tact 데이터를 열지 못했어요.")
            alert.informativeText = ErrorText.show(error)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        self.model = model
        updates.start()
        model.settings.applyAppearance()
        model.launch()
        Notifier.requestPermission()

        let popover = PopoverModel(app: model)
        let actions = AppActions(
            openWindow: { [weak self] in self?.showWindow() },
            addFolder: { [weak self] in
                self?.statusItem?.closePopover()
                // Asked for from the tile that says where to save: it is picked there at once.
                if let folder = FolderChooser.choose(for: model.queue) {
                    popover.pick(folder)
                    popover.reopen?()
                }
            },
            openMeeting: { [weak self] id in
                self?.statusItem?.closePopover()
                self?.window?.show(meeting: id)
            },
            checkForUpdates: { [weak self] in self?.updates.check() },
            quit: { NSApp.terminate(nil) }
        )
        statusItem = StatusItemController(model: model, popover: popover, updates: updates, actions: actions)
        window = MainWindowController(model: model, updates: updates, actions: actions, navigation: navigation)
        hotkey = Hotkey { [weak self] in
            if !popover.toggleRecording() {
                self?.statusItem?.show()
            }
        }
        model.settings.onShowsInDockChange = { [weak self] in self?.applyDock() }
        // Reopened from the setup, whose download may have finished in between.
        let reopened = model.access.takeReopened()
        // An app opened from the Dock shows its window. At login nobody asked for one.
        let opened = model.settings.showsInDock && !atLogin
        if reopened || opened || !model.models.isReady(modelID: model.settings.modelID) {
            showWindow()
        }
    }

    /// Whether macOS opened Tact as a login item. Only known while the launch is being handled.
    private static var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Puts Tact in the Dock or takes it out. macOS takes the front away from an app that leaves the
    /// Dock, so the window the switch is in is brought back.
    private func applyDock() {
        guard let model else {
            return
        }
        NSApp.setActivationPolicy(model.settings.showsInDock ? .regular : .accessory)
        DispatchQueue.main.async { [weak self] in self?.showWindow() }
    }

    /// A click on the Dock icon, or opening Tact again: the window, never the popover.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.recorder.isRecording else {
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = tr("Stop recording and quit?", "녹음을 정지하고 종료할까요?")
        alert.informativeText = tr("The recording so far will be saved.", "지금까지 녹음한 내용은 저장돼요.")
        alert.addButton(withTitle: tr("Stop and Quit", "정지하고 종료"))
        alert.addButton(withTitle: tr("Cancel", "취소"))
        guard alert.runModal() == .alertFirstButtonReturn else {
            model.access.cancelReopening()
            return .terminateCancel
        }
        model.recorder.stop()
        Task {
            while model.recorder.isRecording {
                try? await Task.sleep(for: .milliseconds(100))
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.presentation.restoreBeforeQuit()
    }

    func showWindow(page: Page? = nil) {
        statusItem?.closePopover()
        window?.show(page: page)
    }

    /// A menu bar command, for the main window's page.
    func send(_ command: Navigation.Command) {
        statusItem?.closePopover()
        window?.send(command)
    }
}

/// App-level actions views can trigger without knowing about AppKit controllers.
struct AppActions: Sendable {
    var openWindow: @MainActor @Sendable () -> Void
    var addFolder: @MainActor @Sendable () -> Void
    var openMeeting: @MainActor @Sendable (UUID) -> Void
    var checkForUpdates: @MainActor @Sendable () -> Void
    var quit: @MainActor @Sendable () -> Void
}

extension EnvironmentValues {
    @Entry var appActions = AppActions(openWindow: {}, addFolder: {}, openMeeting: { _ in }, checkForUpdates: {}, quit: {})
}
