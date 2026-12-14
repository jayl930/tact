import AppKit
import DesignSystem
import SwiftUI

/// A name that is plain text. Clicking it does nothing: a "Change name" button or menu item next to it
/// opens a field with Cancel and Save. Return or a click elsewhere saves, Esc and Cancel don't. An empty
/// name keeps the old one.
struct EditableTitle: View {
    let name: String
    let size: CGFloat
    @Binding var editing: Bool
    let save: (String) -> Void
    @State private var text = ""
    /// Set on mouse-down on Cancel, before the click elsewhere would save.
    @State private var cancelling = false
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            HStack(spacing: 6) {
                TextField(tr("Name", "이름"), text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: size, weight: .semibold))
                    .kerning(-0.3)
                    .typing($focused)
                    .onSubmit(commit)
                    .onExitCommand(perform: cancel)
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
                    .frame(height: size + 16)
                    .background(Palette.faint, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline, lineWidth: 1.5))
                    .padding(.leading, -4)
                HeaderButton(tr("Cancel", "취소"), style: .quiet, action: cancel)
                    .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in cancelling = true })
                HeaderButton(tr("Save", "저장"), style: .filled, action: commit)
            }
        } else {
            Text(name)
                .font(.system(size: size, weight: .semibold))
                .kerning(-0.3)
                .lineLimit(1)
                .truncationMode(.tail)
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
        editing = false
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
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

        var body: some View {
            let down = pressed && enabled
            label
                .brightness(down ? (scheme == .dark ? 0.1 : -0.07) : 0)
                .scaleEffect(down ? scale : 1)
                .animation(.easeOut(duration: down ? 0.06 : 0.16), value: down)
        }
    }
}

extension ButtonStyle where Self == PressStyle {
    /// Buttons and tiles.
    static var pressable: PressStyle { PressStyle() }
    /// A whole row: a smaller dip.
    static var pressableRow: PressStyle { PressStyle(scale: 0.985) }
    /// A bare icon: a bigger dip.
    static var pressableIcon: PressStyle { PressStyle(scale: 0.92) }
}

/// A small button beside a page's title, such as "Change name" or "Delete". In a narrow window
/// `iconOnly` keeps the icon and moves the title to the tooltip.
struct HeaderButton: View {
    enum Style {
        /// On a tile.
        case tile
        /// On a tile, in the warning color: Delete.
        case danger
        /// Text only: Cancel.
        case quiet
        /// The main step: Save.
        case filled
        /// The red one that does it: Delete in a confirmation.
        case destructive
    }

    let title: String
    var systemImage: String?
    var style = Style.tile
    var iconOnly = false
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, systemImage: String? = nil, style: Style = .tile, iconOnly: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.style = style
        self.iconOnly = iconOnly
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).textRole(.small)
                }
                if !iconOnly || systemImage == nil {
                    Text(title).lineLimit(1).fixedSize()
                }
            }
            .font(.system(size: 12, weight: style == .filled || style == .destructive ? .semibold : .regular))
            .foregroundStyle(foreground)
            .padding(.horizontal, iconOnly && systemImage != nil ? 0 : 12)
            .frame(minWidth: 28, minHeight: 28)
            .background(background, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }

    private var foreground: Color {
        switch style {
        case .tile: Palette.text
        case .danger: Palette.warning
        case .quiet: hovering ? Palette.text : Palette.secondary
        case .filled: Palette.buttonForeground
        case .destructive: .white
        }
    }

    private var background: Color {
        switch style {
        case .tile, .danger: hovering ? Palette.control : Palette.tile
        case .quiet: hovering ? Palette.rowHover : .clear
        case .filled: Palette.buttonBackground
        case .destructive: Palette.failed
        }
    }
}

/// Asks before deleting, in place: "Delete Minji? Their voice goes too." with Cancel and Delete.
struct InlineConfirm: View {
    let question: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(question)
                .textRole(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HeaderButton(tr("Cancel", "취소"), style: .quiet, action: cancel)
            HeaderButton(tr("Delete", "삭제"), style: .destructive, action: confirm)
        }
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 6))
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
    }
}

extension View {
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

/// "…": what else can be done with the item shown.
struct MoreMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu(content: content) {
            Image(systemName: "ellipsis")
                .textRole(.body)
                .foregroundStyle(Palette.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(tr("More", "더 보기"))
    }
}

/// A dashed pill that opens a menu of things to add.
struct AddMenu<Content: View>: View {
    let title: String
    var plus = false
    var height: CGFloat = 26
    var fontSize: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 6) {
                if plus {
                    Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                }
                Text(title).font(.system(size: fontSize))
            }
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, plus ? 12 : 10)
            .frame(height: height)
            .overlay(Capsule(style: .circular).strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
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
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A titled part of a detail page, under a hairline.
struct DetailSection<Content: View>: View {
    let title: String
    /// Small text at the far end of the title's line.
    var detail: String?
    /// The line above it; off for the first section, which the line under the header already separates.
    var rule = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).textRole(.secondary, emphasized: true)
                Spacer()
                if let detail {
                    Text(detail).textRole(.small).foregroundStyle(Palette.secondary)
                }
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

/// A quiet rounded button for a page's next step.
struct OutlineButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .textRole(.secondary, emphasized: true)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(Palette.faint, in: Capsule())
                .overlay(Capsule(style: .circular).strokeBorder(hovering ? Palette.outlineHover : Palette.outline, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
    }
}

extension TextField where Label == Text {
    /// The hint shown while it is empty is quieter than what is typed.
    init(hint: String, text: Binding<String>) {
        self.init(hint, text: text, prompt: Text(hint).foregroundStyle(Palette.secondary))
    }
}
