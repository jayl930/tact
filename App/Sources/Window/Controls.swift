import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// A name that is plain text. Clicking it does nothing: a "Change name" button or menu item next to it
/// opens a field with Cancel and Save. Return or a click elsewhere saves, Esc and Cancel don't. An empty
/// name keeps the old one.
struct EditableTitle: View {
    let name: String
    let size: CGFloat
    @Binding var editing: Bool
    /// Lines the name may take before it is cut short; the whole name is in the tooltip.
    var lines = 1
    /// True for a name that can't be used: the field stays open with it, so it can be changed.
    var refuses: (String) -> Bool = { _ in false }
    /// Each change to the text, so a note about the last try can go.
    var edited: () -> Void = {}
    let save: (String) -> Void
    @State private var text = ""
    /// Set on mouse-down on Cancel, before the click elsewhere would save.
    @State private var cancelling = false
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            field
        } else {
            Text(name)
                .font(.system(size: size, weight: .semibold))
                .kerning(-0.3)
                .lineLimit(lines)
                // A name that wraps may also get a little smaller before it is cut short.
                .minimumScaleFactor(lines > 1 ? 0.8 : 1)
                .truncationMode(.tail)
                .help(name)
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            TextField(tr("Name", "이름"), text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: size, weight: .semibold))
                .kerning(-0.3)
                .typing($focused)
                .onSubmit(commit)
                .onExitCommand(perform: cancel)
                .onChange(of: text) { edited() }
                .onChange(of: focused) { _, now in
                    if !now {
                        // After the click that took the keyboard away has reached Cancel, if it was Cancel.
                        Task { @MainActor in finish() }
                    }
                }
                .onLeave(finish)
                .onAppear {
                    text = name
                    cancelling = false
                }
                .accessibilityLabel(tr("Name", "이름"))
                .padding(.horizontal, 10)
                // The control height, plus room for a large title's descenders.
                .frame(height: Metrics.control + 4)
                .background(Palette.faint, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline, lineWidth: 1.5))
                // The box grows outward: the name stays exactly where it was before editing began.
                .padding(.leading, -10)
            HStack(spacing: 6) {
                ActionButton(tr("Cancel", "취소"), kind: .quiet, action: cancel)
                    .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in cancelling = true })
                ActionButton(tr("Save", "저장"), kind: .primary, action: commit)
            }
            .fadesIn()
        }
    }

    /// Return or Save: saves even after a press on Cancel that was dragged away and never became a click.
    private func commit() {
        cancelling = false
        finish()
    }

    private func cancel() {
        cancelling = true
        text = name
        editing = false
    }

    private func finish() {
        guard editing, !cancelling else {
            return
        }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, typed != name, refuses(typed) {
            focused = true
            return
        }
        editing = false
        if !typed.isEmpty, typed != name {
            save(typed)
        }
    }
}

/// How a control looks while the pointer is down on it: it dips a little and its fill deepens at once,
/// then eases back, so even a quick click shows. A control that is off shows no press.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        Pressed(label: configuration.label, pressed: configuration.isPressed, scale: scale)
    }

    private struct Pressed: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let scale: CGFloat
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced

        var body: some View {
            let down = pressed && enabled
            label
                .brightness(down ? (scheme == .dark ? 0.1 : -0.07) : 0)
                // With Reduce Motion only the fill deepens.
                .scaleEffect(down && !reduced ? scale : 1)
                .animation(Motion.press(down), value: down)
        }
    }
}

/// A row in a page's list while the pointer is down on it: a shade comes in behind it, and the text
/// stays as it is. Dipping or brightening the whole row made its words flicker on every click.
struct RowPressStyle: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: radius)
                    .fill(Palette.rowHover)
                    .opacity(configuration.isPressed ? 1 : 0)
                    .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
            }
    }
}

extension ButtonStyle where Self == PressStyle {
    /// Buttons and tiles.
    static var pressable: PressStyle { PressStyle() }
    /// A whole row: a smaller dip.
    static var pressableRow: PressStyle { PressStyle(scale: 0.985) }
    /// A bare icon: a bigger dip, but no deeper than 95 %: more read as a jolt on a small button.
    static var pressableIcon: PressStyle { PressStyle(scale: 0.95) }
}

/// The kinds of button in the window. Each comes in one shape, `Metrics.control` tall, and
/// shows hover, press, off and keyboard focus the same way.
enum ButtonKind {
    /// The one main step on a screen: Save, Transcribe, an empty page's first step.
    case primary
    /// Every other button: Change name, Download, Allow…, + Add.
    case secondary
    /// Text or an icon that gets a background on hover: Cancel, Filter, Add to favorites, ⋯.
    case quiet
    /// The first step of deleting, in the warning color.
    case danger
    /// The red Delete that confirms it.
    case destructive
}

/// How every `ButtonKind` looks. Also for a `Menu` whose label should look like a button.
struct ActionStyle: ButtonStyle {
    var kind = ButtonKind.secondary
    var size = Metrics.control
    /// An icon alone: a square.
    var square = false

    func makeBody(configuration: Configuration) -> some View {
        Look(label: configuration.label, pressed: configuration.isPressed, kind: kind, size: size, square: square)
    }

    private struct Look: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let kind: ButtonKind
        let size: CGFloat
        let square: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceMotion) private var reduced
        @State private var hovering = false

        var body: some View {
            let down = pressed && enabled
            let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            label
                .font(.system(size: size < Metrics.control ? TextRole.secondary.size : TextRole.body.size, weight: weight))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(foreground)
                .padding(.horizontal, square ? 0 : (size < Metrics.control ? Space.small + 2 : Space.medium))
                .frame(minWidth: size, minHeight: size, maxHeight: size)
                .background(background, in: shape)
                .overlay {
                    if focused {
                        shape.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                    }
                }
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.4)
                .brightness(down ? (scheme == .dark ? 0.1 : -0.07) : 0)
                .scaleEffect(down && !reduced ? (square ? 0.95 : 0.96) : 1)
                .animation(Motion.press(down), value: down)
                .animation(Motion.hovering(hovering), value: hovering)
                .onHover { hovering = $0 }
        }

        private var hot: Bool { hovering && enabled }

        private var weight: Font.Weight {
            switch kind {
            case .primary, .destructive: .semibold
            case .secondary, .danger: .medium
            case .quiet: .regular
            }
        }

        private var foreground: Color {
            switch kind {
            case .primary: Palette.buttonForeground
            case .secondary: Palette.text
            case .quiet: hot ? Palette.text : Palette.secondary
            case .danger: Palette.warning
            // On the light red of dark mode, white is hard to read.
            case .destructive: scheme == .dark ? Palette.buttonForeground : .white
            }
        }

        private var background: Color {
            switch kind {
            case .primary: Palette.buttonBackground.opacity(hot ? 0.88 : 1)
            case .secondary, .danger: hot ? Palette.control : Palette.tile
            case .quiet: hot ? Palette.rowHover : .clear
            case .destructive: Palette.failed.opacity(hot ? 0.88 : 1)
            }
        }
    }
}

/// A button of one of the `ButtonKind`s, with a title, an icon, or both. `iconOnly` keeps the icon and
/// moves the title to the tooltip and VoiceOver: a bare icon, or a header button in a narrow window.
struct ActionButton: View {
    let title: String
    var systemImage: String?
    var kind = ButtonKind.secondary
    var iconOnly = false
    var size = Metrics.control
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, kind: ButtonKind = .secondary, iconOnly: Bool = false,
         size: CGFloat = Metrics.control, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.kind = kind
        self.iconOnly = iconOnly
        self.size = size
        self.action = action
    }

    private var bare: Bool { iconOnly && systemImage != nil }

    var body: some View {
        if bare {
            button.help(title)
        } else {
            button
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: size < Metrics.control ? 10 : 11, weight: .semibold))
                        .accessibilityHidden(!bare)
                }
                if !bare {
                    Text(title)
                }
            }
        }
        .buttonStyle(ActionStyle(kind: kind, size: size, square: bare))
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }
}

/// Asks before deleting, in place: "Delete Minji? Their voice goes too." with Cancel and Delete.
struct InlineConfirm: View {
    let question: String
    /// "Remove" where nothing is deleted, like a folder taken off the list.
    var confirmTitle = tr("Delete", "삭제")
    var cancelTitle = tr("Cancel", "취소")
    var confirmKind = ButtonKind.destructive
    /// Nil for a question that can wait: Esc is for the menu over it then.
    var cancelKey: KeyboardShortcut? = .cancelAction
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(question)
                .textRole(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            // Esc answers no, as in every other question on the Mac. Return is not yes: deleting
            // takes a click.
            ActionButton(cancelTitle, kind: .quiet) { answer(cancel) }
                .keyboardShortcut(cancelKey)
            ActionButton(confirmTitle, kind: confirmKind) { answer(confirm) }
        }
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 6))
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
    }

    private func answer(_ action: () -> Void) {
        SecondClick.ignore()
        action()
    }
}

/// Fades in when it appears, like the buttons that take another's place in a header.
private struct FadeIn: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(Motion.swap) { shown = true }
            }
    }
}

extension View {
    /// Fades in over `Motion.swap` when it appears.
    func fadesIn() -> some View {
        modifier(FadeIn())
    }

    /// For a field that appears to be typed in.
    func takesKeyboard(_ focused: FocusState<Bool>.Binding) -> some View {
        self.focused(focused)
            .onAppear {
                // Once it is in the window. Right away, the field typed in before may keep the keyboard.
                Task { focused.wrappedValue = true }
            }
    }

    /// Takes the keyboard, and gives it up on a click elsewhere.
    func typing(_ focused: FocusState<Bool>.Binding) -> some View {
        takesKeyboard(focused)
            .onReceive(NotificationCenter.default.publisher(for: MainWindowController.clickedElsewhere)) { _ in
                focused.wrappedValue = false
            }
    }

    /// Runs when this goes away: another page, or the main window closing or Tact quitting, which leave
    /// SwiftUI's views in place.
    func onLeave(_ action: @escaping () -> Void) -> some View {
        onDisappear(perform: action)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in action() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
                if (notification.object as? NSWindow)?.identifier == MainWindowController.id {
                    action()
                }
            }
    }
}

/// "⋯": what else can be done with the item shown, in the window's menu.
struct MoreMenu<Content: View>: View {
    var width: CGFloat = 200
    @ViewBuilder let content: () -> Content
    @State private var open = false

    var body: some View {
        ActionButton(tr("More", "더 보기"), systemImage: "ellipsis", kind: .quiet, iconOnly: true) { open.toggle() }
            // It sits at the right end of a header, so the menu's right edge lines up with the button's.
            .tactMenu(isPresented: $open, width: width, trailing: true) { _ in content() }
    }
}

/// "+ Add …": a secondary button that opens the window's menu of things to add to what the page shows.
struct AddMenu<Content: View>: View {
    let title: String
    /// What VoiceOver says, when the title alone is too short to tell.
    var label: String?
    /// Just the plus, where a row has no room for the title.
    var iconOnly = false
    @ViewBuilder let content: () -> Content
    @State private var open = false

    var body: some View {
        ActionButton(iconOnly ? label ?? title : title, systemImage: "plus", iconOnly: iconOnly) { open.toggle() }
            .accessibilityLabel(label ?? title)
            .tactMenu(isPresented: $open) { height in ScrollingMenu(height: height, content: content) }
    }
}

/// Rows close up as soon as one is removed, so the second click of a double-click would land on the
/// next row's ×. Removals closer together than this are one click.
@MainActor
enum RemoveGuard {
    private static var last = ContinuousClock.now - .seconds(1)

    static func allows() -> Bool {
        let now = ContinuousClock.now
        guard now - last > .milliseconds(400) else {
            return false
        }
        last = now
        return true
    }
}

/// A small × that takes something off a list.
struct RemoveButton: View {
    let label: String
    var size: CGFloat = 24
    let action: () -> Void
    @State private var hovering = false

    init(_ label: String, size: CGFloat = 24, action: @escaping () -> Void) {
        self.label = label
        self.size = size
        self.action = action
    }

    var body: some View {
        Button {
            if RemoveGuard.allows() {
                action()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(hovering ? Palette.text : Palette.secondary)
                .frame(width: size, height: size)
                .background(hovering ? Palette.sentence : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableIcon)
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A titled part of a detail page, under a hairline.
struct DetailSection<Content: View, Accessory: View>: View {
    let title: String
    /// Small text at the far end of the title's line.
    var detail: String?
    /// The line above it; off for the first section, which the line under the header already separates.
    var rule = true
    var explanation: Explanation?
    /// The choice in use, of those `explanation` explains.
    var choice: Int?
    @ViewBuilder let content: () -> Content
    /// A button at the far end of the title's line, such as "+ Add".
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(title).textRole(.secondary, emphasized: true)
                    if let explanation {
                        // As tall as the title: the "?" doesn't push the section apart.
                        ExplanationButton(about: explanation, current: choice).padding(.vertical, -4)
                    }
                }
                Spacer()
                if let detail {
                    Text(detail).textRole(.small).foregroundStyle(Palette.secondary)
                }
                accessory()
            }
            content()
        }
        .padding(.vertical, 16)
        .overlay(alignment: .top) {
            if rule {
                Hairline()
            }
        }
    }
}

extension DetailSection where Accessory == EmptyView {
    init(title: String, detail: String? = nil, rule: Bool = true, explanation: Explanation? = nil, choice: Int? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, detail: detail, rule: rule, explanation: explanation, choice: choice,
                  content: content, accessory: { EmptyView() })
    }
}

/// A value that opens a menu of the other choices: "In person ⌄". One look on every page that has one,
/// so it is not mistaken for the popover's tiles, which change on a click.
struct PopUpValue<Choices: View>: View {
    /// What the value is, for VoiceOver.
    let label: String
    let value: String
    var width: CGFloat = 200
    /// The menu's right edge lines up with the value's, as at the end of a row.
    var trailing = true
    /// Without the tile behind it, for a row inside a box that is already one.
    var plain = false
    /// For choices there can be more of than fit.
    var scrolls = false
    @ViewBuilder let choices: () -> Choices
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Text(value).textRole(.secondary).lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.leading, plain ? 0 : 10)
            .padding(.trailing, plain ? 0 : 8)
            .frame(height: Metrics.control)
            .background(plain ? Color.clear : Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        // Its own width wherever there is room; in a row too narrow for it the value is cut short with
        // "…" instead of pushing the page wider than the window.
        .fixedSize(horizontal: false, vertical: true)
        .tactMenu(isPresented: $open, width: width, trailing: trailing) { height in
            if scrolls {
                ScrollingMenu(height: height, content: choices)
            } else {
                choices()
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

extension TextField where Label == Text {
    /// The hint shown while it is empty is quieter than what is typed.
    init(hint: String, text: Binding<String>) {
        self.init(hint, text: text, prompt: Text(hint).foregroundStyle(Palette.secondary))
    }
}

/// A switch in the app's own black and white instead of the system's accent color.
struct PlainSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Palette.on : Palette.control)
                .frame(width: 34, height: 20)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Palette.background).frame(width: 16, height: 16).padding(2)
                }
                .animation(Motion.swap, value: configuration.isOn)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The small spinner for work that may be quick: it holds its place at once but shows only once the
/// work has taken `Motion.spinnerDelay`, so a check that answers at once doesn't flash it.
struct Spinner: View {
    @State private var shown = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .opacity(shown ? 1 : 0)
            .task {
                try? await Task.sleep(for: Motion.spinnerDelay)
                withAnimation(Motion.swap) { shown = true }
            }
    }
}
