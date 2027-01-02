import AppKit
import DesignSystem
import os
import SwiftUI
import TactCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItemController?
    private var window: MainWindowController?
    private var meetingCard: MeetingCardController?
    private var liveDrawer: LiveDrawerController?
    private var typingPanel: TypingPanelController?
    /// The main window's page. The File menu names what ⌘N makes on it.
    let navigation = Navigation()
    private let updates = Updates()
    /// Putting Tact in the Dock or taking it out, while it goes on.
    private var dockChange: Task<Void, Never>?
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
        // A QA run can start Tact slow, or as with Reduce Motion on. Taken before any view is drawn.
        if Motion.Playback.takeLaunchValues(from: ProcessInfo.processInfo.environment) {
            let speed = Motion.Playback.speed
            let reduced = Motion.Playback.reducedOverride == true ? "on" : "as the system has it"
            logger.notice("Motion in this run: speed \(speed, privacy: .public), Reduce Motion \(reduced, privacy: .public)")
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
                // Asked for from the setting that says where to save: it is picked there at once.
                if let folder = FolderChooser.choose(for: model.queue) {
                    popover.frontCards.pick(folder)
                    popover.reopen?()
                }
            },
            openMeeting: { [weak self] id in
                self?.statusItem?.closePopover()
                self?.window?.show(meeting: id)
            },
            openTranscript: { [weak self] id in
                self?.statusItem?.closePopover()
                self?.window?.show(transcript: id)
            },
            checkForUpdates: { [weak self] in self?.updates.check() },
            quit: { NSApp.terminate(nil) }
        )
        let statusItem = StatusItemController(model: model, popover: popover, updates: updates, actions: actions)
        self.statusItem = statusItem
        model.queue.onNoAnswer = { [weak statusItem] in statusItem?.endTyping() }
        makeCards(model: model, popover: popover, statusItem: statusItem)
        window = MainWindowController(model: model, updates: updates, actions: actions, navigation: navigation)
        openClickedNotes(model: model, actions: actions)
        hearShortcut(model: model, popover: popover)
        model.settings.onShowsInDockChange = { [weak self] in self?.applyDock() }
        NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyDock() }
        }
        // Reopened from the setup, whose download may have finished in between.
        let reopened = model.access.takeReopened()
        // An app opened from the Dock shows its window. At login nobody asked for one.
        let opened = model.settings.showsInDock && !atLogin
        if reopened || opened || !model.models.isReady(modelID: model.settings.modelID) {
            showWindow()
            if !atLogin {
                comeForward()
            }
        }
    }

    /// A click on a notification about a note opens it. One that was deleted meanwhile leaves the window.
    private func openClickedNotes(model: AppModel, actions: AppActions) {
        Notifier.onOpen = { [library = model.library] id in
            if library.recordings.contains(where: { $0.id == id }) {
                actions.openTranscript(id)
            } else {
                actions.openWindow()
            }
        }
    }

    private func hearShortcut(model: AppModel, popover: PopoverModel) {
        model.hotkey.onPress = { [weak self] in
            if !popover.recordNew() {
                self?.statusItem?.show()
            }
        }
        model.hotkey.listen()
    }

    /// What floats beside the popover: the card that asks about a meeting, the live text's drawer, and voice
    /// typing's pill.
    private func makeCards(model: AppModel, popover: PopoverModel, statusItem: StatusItemController) {
        let card = MeetingCardController(model: model, asker: MeetingAsker(app: model, popover: popover)) { [weak statusItem] in
            statusItem?.iconSpot
        }
        meetingCard = card
        let drawer = LiveDrawerController(model: model) { [weak statusItem] in
            statusItem?.iconSpot?.screen
        } onUse: { [weak statusItem] in
            statusItem?.closePopover()
        }
        liveDrawer = drawer
        statusItem.onOpenChange = { [weak card, weak drawer, weak statusItem] open in
            card?.popoverIsOpen = open
            if open {
                drawer?.use(statusItem?.iconSpot?.screen)
            }
        }
        typingPanel = TypingPanelController(pill: model.typing.pill)
        model.typing.openModelSettings = { [weak self] in
            self?.navigation.settingsSection = .model
            self?.showWindow(page: .settings)
            // The click was on the pill, which leaves the app that is typed into in front.
            self?.comeForward()
        }
    }

    /// Whether macOS opened Tact as a login item. Only known while the launch is being handled.
    private static var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Puts Tact in the Dock or takes it out, one change at a time: macOS needs a moment for each, and
    /// changes in quick succession left extra icons in the Dock. Ends as the switch was left.
    /// In full screen, where the Dock is hidden, it waits for the end of that: macOS would pull the menu
    /// bar down over the page and leave it there.
    private func applyDock() {
        guard dockChange == nil, wantedPolicy != NSApp.activationPolicy() else {
            return
        }
        dockChange = Task { [weak self] in
            self?.window?.holdOnTop(true)
            while let self, let policy = self.wantedPolicy, policy != NSApp.activationPolicy(),
                  self.window?.isFullScreen != true, NSApp.setActivationPolicy(policy) {
                // macOS sends an app that leaves the Dock to the back twice, the second time about 0.2 s
                // later. The window the switch is in stays on top meanwhile, instead of blinking behind.
                for wait in [300, 200, 200, 300] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    // Coming forward opens the window, so not when it has been closed meanwhile.
                    if !NSApp.isActive, self.window?.isShown == true {
                        self.comeForward()
                    }
                }
            }
            self?.window?.holdOnTop(false)
            self?.dockChange = nil
        }
    }

    private var wantedPolicy: NSApplication.ActivationPolicy? {
        model.map { $0.settings.showsInDock ? .regular : .accessory }
    }

    /// Brings the window in front of other apps when no click on Tact just asked for it. `NSApp.activate()`
    /// is only a request then, and macOS turns it down. Opening Tact again is what a click in the Dock
    /// does: it comes back as `applicationShouldHandleReopen`.
    private func comeForward() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration, completionHandler: nil)
    }

    /// A click on the Dock icon, or opening Tact again: the window, never the popover.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        statusItem?.endTyping()
        window?.endTyping()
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
        ChildProcess.running.stopAll()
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
    var openTranscript: @MainActor @Sendable (UUID) -> Void
    var checkForUpdates: @MainActor @Sendable () -> Void
    var quit: @MainActor @Sendable () -> Void
}

extension EnvironmentValues {
    @Entry var appActions = AppActions(
        openWindow: {}, addFolder: {}, openMeeting: { _ in }, openTranscript: { _ in }, checkForUpdates: {}, quit: {}
    )
}
