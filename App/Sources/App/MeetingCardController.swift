import AppKit
import DesignSystem
import SwiftUI

/// The small card under the menu bar icon that asks about a meeting. It comes without being asked for,
/// so it never takes the keyboard from the app in front, except while its list of meetings is open.
///
/// Built like the popover (see StatusItemController): the card hangs from the top of a see-through view
/// of a fixed size, and the panel around it is cut to what shows, so a click beside it reaches what is
/// underneath.
@MainActor
final class MeetingCardController: NSObject, NSWindowDelegate {
    private let panel = MeetingCardPanel()
    private let asker: MeetingAsker
    /// Where the card hangs from: the middle of the icon, and its screen.
    private let anchor: () -> (point: NSPoint, screen: NSScreen?)?
    private let container: MeetingCardContainer
    private var shrink: Task<Void, Never>?
    /// The popover has the same Record and Stop, in the same place.
    var popoverIsOpen = false { didSet { follow() } }

    private static let width = MeetingCard.width + MeetingCard.margin * 2
    private static let closedHeight = MeetingCard.topMargin + MeetingCard.height + MeetingCard.margin + 8
    /// With the list of meetings open.
    private static let openHeight: CGFloat = 440

    init(model: AppModel, asker: MeetingAsker, anchor: @escaping () -> (point: NSPoint, screen: NSScreen?)?) {
        self.asker = asker
        self.anchor = anchor
        container = MeetingCardContainer { [weak asker] in asker?.pointerIsOn = $0 }
        super.init()
        let hosting = FirstClickHostingView(rootView: MeetingCard()
            .environment(asker)
            .environment(model.library))
        hosting.sizingOptions = []
        hosting.autoresizingMask = []
        hosting.frame = NSRect(x: 0, y: 0, width: Self.width, height: Self.openHeight)
        container.addSubview(hosting)
        panel.contentView = container
        panel.delegate = self
        asker.onChange = { [weak self] in self?.follow() }
        followList()
        follow()
    }

    private func follow() {
        if asker.isAsking, !popoverIsOpen {
            show()
        } else {
            hide()
        }
    }

    private func show() {
        guard !panel.isVisible || panel.isFadingOut else {
            return
        }
        panel.finishFadingOut()
        guard let (point, screen) = anchor() else {
            return
        }
        var origin = NSPoint(x: point.x - Self.width / 2, y: point.y)
        if let screen = screen ?? NSScreen.main {
            // The menu bar, and the icon with it, can be hidden: by a full screen app, or by Presentation Mode.
            let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
            origin.y = min(origin.y, top)
            let (left, right) = (screen.visibleFrame.minX, screen.visibleFrame.maxX)
            origin.x = min(max(origin.x, left + 8 - MeetingCard.margin), right - Self.width + MeetingCard.margin - 8)
        }
        let top = origin.y - 6 + MeetingCard.topMargin
        shrink?.cancel()
        panel.setFrame(NSRect(x: origin.x, y: top - Self.closedHeight, width: Self.width, height: Self.closedHeight), display: true)
        container.layoutSubtreeIfNeeded()
        asker.cardIsIn = false
        panel.orderFrontRegardless()
        // On the next turn, so it is drawn unseen first and the fade has a start.
        DispatchQueue.main.async { [weak self] in
            guard let self, panel.isVisible, !panel.isFadingOut else {
                return
            }
            withAnimation(Motion.fade) { self.asker.cardIsIn = true }
        }
    }

    private func hide() {
        guard panel.isVisible, !panel.isFadingOut else {
            return
        }
        asker.pointerIsOn = false
        panel.fadeOut { [weak self] in
            self?.asker.cardIsIn = false
        }
    }

    // MARK: The list of meetings

    /// Makes room for the list before it opens, and takes it back once it has faded.
    private func followList() {
        let open = withObservationTracking { asker.listShown } onChange: { [weak self] in
            // Told just before it changes.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.followList() }
            }
        }
        shrink?.cancel()
        guard panel.isVisible else {
            return
        }
        if open {
            setHeight(Self.openHeight)
            // For Esc, and for its rows to light up under the pointer.
            panel.takesKeyboard = true
            panel.makeKey()
        } else {
            panel.giveKeyboardBack()
            shrink = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Motion.menuOutSeconds + 0.1))
                if !Task.isCancelled {
                    self?.setHeight(Self.closedHeight)
                }
            }
        }
    }

    private func setHeight(_ height: CGFloat) {
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
    }

    /// A click in another app closes the list, like any menu.
    func windowDidResignKey(_ notification: Notification) {
        asker.listShown = false
    }
}

/// Takes the keyboard only while it may.
private final class MeetingCardPanel: MenuBarPanel {
    var takesKeyboard = false

    override var canBecomeKey: Bool { takesKeyboard }

    /// macOS hands the keyboard back to the window that had it when this one goes, so it goes and comes
    /// back in one turn.
    func giveKeyboardBack() {
        takesKeyboard = false
        if isKeyWindow {
            orderOut(nil)
            orderFrontRegardless()
        }
    }
}

/// Tells when the pointer is on the card. SwiftUI's own hover may wait for the panel to have the
/// keyboard, which this one doesn't take.
private final class MeetingCardContainer: FlippedView {
    private let onPointer: (Bool) -> Void

    init(onPointer: @escaping (Bool) -> Void) {
        self.onPointer = onPointer
        super.init(frame: .zero)
        // The card and the × on its corner.
        let card = NSRect(x: MeetingCard.margin, y: MeetingCard.topMargin, width: MeetingCard.width, height: MeetingCard.height)
        addTrackingArea(NSTrackingArea(rect: card.insetBy(dx: -8, dy: -8), options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    override func mouseEntered(with event: NSEvent) {
        onPointer(true)
    }

    override func mouseExited(with event: NSEvent) {
        onPointer(false)
    }
}

/// The first click presses what is under it, instead of only bringing the panel to the front.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
