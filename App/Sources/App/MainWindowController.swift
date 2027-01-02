import AppKit
import Darwin
import SwiftUI
import TactCore

/// The floating main window: transcripts, meetings, people, settings. It takes most of Tact's memory, so
/// it is let go once it has been closed a while and made again when it is next opened.
@MainActor
final class MainWindowController {
    static let id = NSUserInterfaceItemIdentifier("TactMainWindow")
    static let clickedElsewhere = Notification.Name("TactClickedElsewhere")

    private let model: AppModel
    private let actions: AppActions
    private var window: PageWindow?
    private let navigation: Navigation
    private var clicks: Any?
    private var keys: Any?
    private let deletions: Deletions
    private let presence = FolderPresence()
    private let updates: Updates
    /// Lets go of the closed window, unless it is opened again first.
    private var letGo: Task<Void, Never>?

    init(model: AppModel, updates: Updates, actions: AppActions, navigation: Navigation) {
        self.model = model
        self.updates = updates
        self.actions = actions
        self.navigation = navigation
        deletions = Deletions(library: model.library, queue: model.queue, summarizer: model.summarizer, navigation: navigation)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] notification in
            let closed = (notification.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                if let self, let window = self.window, closed == ObjectIdentifier(window) {
                    // Closing the window over the intro is one more way to be done with it.
                    self.navigation.showsIntro = false
                    self.letGoSoon()
                }
            }
        }
    }

    /// Not at once: a window closed by mistake, or opened again right away, is back as it was.
    private func letGoSoon() {
        letGo?.cancel()
        letGo = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, self?.dropWindow() == true else {
                return
            }
            // Once the views are gone, which takes a few turns. What was freed otherwise still counts as Tact's.
            try? await Task.sleep(for: .seconds(2))
            _ = malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func dropWindow() -> Bool {
        guard let window, !window.isVisible, !window.isMiniaturized else {
            return false
        }
        for monitor in [clicks, keys].compactMap(\.self) {
            NSEvent.removeMonitor(monitor)
        }
        (clicks, keys) = (nil, nil)
        // Its place stays saved under the name for the next one: without its content it shrinks.
        window.setFrameAutosaveName("")
        window.contentViewController = nil
        self.window = nil
        // The next one's content says it again when it is so.
        navigation.settingUp = false
        model.library.dropWhole()
        model.voices.dropMeasured()
        return true
    }

    func show(page: Page? = nil, meeting: UUID? = nil, transcript: UUID? = nil) {
        if let page {
            navigation.page = page
        }
        if let meeting {
            navigation.meeting = meeting
            navigation.page = .meetings
        }
        if let transcript {
            navigation.open(transcript: transcript)
        }
        letGo?.cancel()
        // Not merely behind other windows, in the Dock or hidden with the app: then it goes on as it was.
        let opens = window.map { !$0.isVisible && !$0.isMiniaturized && !NSApp.isHidden } ?? true
        if window == nil {
            let window = PageWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1_060, height: 660),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.identifier = Self.id
            // Tact keeps the window's place itself. What macOS kept from a run that was cut short could undo it.
            window.isRestorable = false
            // The smallest size comes from the content: the window's own `minSize` is replaced by it.
            window.contentViewController = NSHostingController(rootView: root.frame(minWidth: 860, minHeight: 520))
            // Setting the content shrinks the window to it. The place it was left in, if any, comes last.
            window.setContentSize(NSSize(width: 1_060, height: 660))
            window.center()
            let place = Self.savedFrame
            window.setFrameAutosaveName(Self.id.rawValue)
            // Taking the name moves the window to the display in use. One left on another goes back there.
            if let place {
                window.setFrame(place, display: false)
            }
            self.window = window
            deletions.undoManager = window.undoManager
            watchClicks(in: window)
            watchKeys(in: window)
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        if opens {
            // A window that opens puts the keyboard in its first field, where the page's keys did nothing.
            window?.makeFirstResponder(nil)
        }
    }

    /// What is being typed in the window is kept, with the syllable that isn't finished.
    func endTyping() {
        window?.endTyping()
    }

    /// The window's content, with all that its pages read.
    private var root: some View {
        MainWindow()
            .watchesFolders()
            .environment(model)
            .environment(model.settings)
            .environment(model.library)
            .environment(model.recorder)
            .environment(model.access)
            .environment(model.hotkey)
            .environment(model.queue)
            .environment(model.models)
            .environment(model.neuralEngine)
            .environment(model.voices)
            .environment(model.listener)
            .environment(model.uploader)
            .environment(model.plugins)
            .environment(model.summarizer)
            .environment(navigation)
            .environment(deletions)
            .environment(presence)
            .environment(updates)
            .environment(\.appActions, actions)
    }

    var isShown: Bool { window?.isVisible == true }
    var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) == true }

    /// Above other apps' windows even while Tact is not in front. A full-screen window has its own space.
    func holdOnTop(_ on: Bool) {
        window?.level = on && !isFullScreen ? .floating : .normal
    }

    /// Where the window was left, read from what AppKit saved: "x y width height", then the display's own.
    /// Nil when its title bar would be on no display there is now: AppKit then finds it a place.
    private static var savedFrame: NSRect? {
        let saved = UserDefaults.standard.string(forKey: "NSWindow Frame \(id.rawValue)") ?? ""
        let numbers = saved.split(separator: " ").compactMap { Double($0) }
        guard numbers.count >= 4 else {
            return nil
        }
        let frame = NSRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        let titleBar = NSPoint(x: frame.midX, y: frame.maxY - 1)
        return NSScreen.screens.contains { $0.visibleFrame.contains(titleBar) } ? frame : nil
    }

    /// A menu item's command, for the page the window shows.
    func send(_ command: Navigation.Command) {
        show()
        navigation.send(command)
    }

    /// Space, the arrow keys, Return and ⌘⌫ act on the page, unless something is being typed in.
    ///
    /// With the keyboard going from button to button (Keyboard navigation in System Settings), Space is the
    /// button's: it goes to what has the keyboard first, and is the page's once it comes back unused. The
    /// others stay the page's: on the Mac Return never presses the button the keyboard is on, and no control
    /// here has a use for the arrows.
    private func watchKeys(in window: PageWindow) {
        window.unused = { [weak self] event in
            Self.command(for: event) == .playPause && self?.act(on: .playPause) == true
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            let taken = MainActor.assumeIsolated {
                if let window, event.window === window, Self.endsSyllable(event, in: window) {
                    return true
                }
                // The next record shortcut is being pressed in Settings, and it may be any of these.
                if self?.model.hotkey.isResting == true {
                    return false
                }
                // ⌃⌘F, the full-screen keys most Mac apps still take beside 🌐F, which the menu shows.
                if let window, event.window === window, event.keyCode == 3,
                   event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .control] {
                    window.toggleFullScreen(nil)
                    return true
                }
                guard let self, let window, event.window === window, !(window.firstResponder is NSText),
                      let command = Self.command(for: event) else {
                    return false
                }
                return command == .playPause && NSApp.isFullKeyboardAccessEnabled ? false : self.act(on: command)
            }
            return taken ? nil : event
        }
    }

    /// Hands a key to the page. One pressed while a menu is open does nothing to the page behind it, and
    /// doesn't beep: Space only stops a voice that is heard. False when nothing came of it.
    private func act(on command: Navigation.Command) -> Bool {
        if navigation.isUnderMenu {
            if command == .playPause {
                model.listener.stop()
            }
            return true
        }
        guard navigation.takes(command) else {
            return false
        }
        navigation.send(command)
        return true
    }

    /// Esc while a syllable is being composed ends that and does nothing more: the next one cancels or closes.
    ///
    /// A Korean input method ends the syllable on Esc and passes the key on, and the field then takes it for a
    /// cancel. So the key goes no further than this. Other languages' have a use of their own for Esc, like
    /// undoing a conversion, so it goes straight to them, past the fields that would take it first.
    private static func endsSyllable(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.keyCode == 53, let text = window.firstResponder as? NSTextView, text.hasMarkedText() else {
            return false
        }
        let composed = (text.string as NSString).substring(with: text.markedRange())
        guard composed.range(of: #"\p{Hangul}"#, options: .regularExpression) != nil else {
            text.inputContext?.handleEvent(event)
            return true
        }
        text.endComposing()
        return true
    }

    private static func command(for event: NSEvent) -> Navigation.Command? {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command {
            return event.keyCode == 51 ? .delete : nil
        }
        guard modifiers.isEmpty else {
            return nil
        }
        switch event.keyCode {
        case 49: return .playPause
        case 123: return .back
        case 124: return .forward
        case 126: return .previous
        case 125: return .next
        case 36, 76: return .rename
        default: return nil
        }
    }

    /// Ends typing on a click elsewhere: tells `typing` fields, and takes the keyboard from any field the
    /// click leaves it in. AppKit only moves it when the click lands on something else that takes it, so
    /// a field kept its ring after a click on a button or an empty part of the page.
    private func watchClicks(in window: NSWindow) {
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak window] event in
            MainActor.assumeIsolated {
                // The text of a paragraph has a box around it that belongs to it.
                if let window, event.window === window, let editor = window.firstResponder as? NSTextView,
                   !editor.bounds.insetBy(dx: -14, dy: -10).contains(editor.convert(event.locationInWindow, from: nil)) {
                    editor.endComposing()
                    NotificationCenter.default.post(name: Self.clickedElsewhere, object: nil)
                    // After the click: a click on another field has given it the keyboard by then.
                    DispatchQueue.main.async { [weak window, weak editor] in
                        if let window, let editor, window.firstResponder === editor {
                            window.makeFirstResponder(nil)
                        }
                    }
                }
            }
            return event
        }
    }
}

/// The window is the last to get a key that nothing in it used.
private final class PageWindow: NSWindow {
    /// True when it did something after all. Otherwise macOS beeps, as for any other key.
    var unused: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if unused?(event) != true {
            super.keyDown(with: event)
        }
    }

    /// However it is closed, typing ends first: the pages save what they know of once they hear that it closes.
    override func close() {
        endTyping()
        super.close()
    }

    func endTyping() {
        (firstResponder as? NSTextView)?.endComposing()
    }
}
