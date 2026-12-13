import AppKit
import DesignSystem
import SwiftUI

/// A name that is plain text until it is clicked, so a page never opens with the cursor in it.
/// Return or a click elsewhere saves, Esc doesn't. An empty name keeps the old one.
struct EditableTitle: View {
    let name: String
    let size: CGFloat
    @Binding var editing: Bool
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField(tr("Name", "이름"), text: $text)
                    .textFieldStyle(.plain)
                    .typing($focused)
                    .onSubmit { focused = false }
                    .onExitCommand {
                        text = name
                        focused = false
                    }
                    .onChange(of: focused) { _, now in
                        if !now {
                            finish()
                        }
                    }
                    .onLeave(finish)
                    .onAppear { text = name }
                    .accessibilityLabel(tr("Name", "이름"))
            } else {
                Button { editing = true } label: {
                    Text(name).lineLimit(1).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Click to rename", "클릭해서 이름 변경"))
                .accessibilityHint(tr("Rename", "이름 변경"))
            }
        }
        .font(.system(size: size, weight: .semibold))
        .kerning(-0.3)
    }

    private func finish() {
        guard editing else {
            return
        }
        editing = false
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, typed != name {
            save(typed)
        }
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
                .font(.system(size: 13, weight: .medium))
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
        .buttonStyle(.plain)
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
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
            }
            content()
        }
        .padding(.vertical, 16)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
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
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(Palette.faint, in: Capsule())
                .overlay(Capsule(style: .circular).strokeBorder(hovering ? Palette.outlineHover : Palette.outline, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

extension TextField where Label == Text {
    /// The hint shown while it is empty is quieter than what is typed.
    init(hint: String, text: Binding<String>) {
        self.init(hint, text: text, prompt: Text(hint).foregroundStyle(Palette.secondary))
    }
}
