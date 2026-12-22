import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// The top of every page and every detail: one band of `Metrics.band`, its content centered in it, so
/// the titles of a list and its detail sit on the same line and nothing moves between pages.
struct HeaderBand<Content: View>: View {
    var inset: CGFloat = Metrics.inset
    /// Taller than the band for a name that wraps, as a meeting's can in a narrow window.
    var grows = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.small) {
            content
        }
        .padding(.horizontal, inset)
        .padding(.vertical, grows ? Space.small : 0)
        .frame(maxWidth: .infinity, minHeight: Metrics.band, maxHeight: grows ? nil : Metrics.band, alignment: .leading)
    }
}

/// The one-point line that separates parts of a page.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1)
    }
}

/// A page's title, as plain text.
struct PageTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .textRole(.title)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Every main page: a list of `Metrics.list`, a hairline, and the detail beside it.
struct ListDetail<ListColumn: View, Detail: View>: View {
    @ViewBuilder let list: ListColumn
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(width: Metrics.list)
                .frame(maxHeight: .infinity, alignment: .top)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            ZStack(alignment: .top) {
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// Where a list's highlight is: the picked row, one turn of the run loop later. A pick first swaps the
/// detail, which can take a few frames to lay out; a slide started in that same update lost those
/// frames and jumped. Started after it, the slide has every frame. It slides to any row: a list that
/// slid only to rows nearby read as sliding some of the time.
struct Highlight<ID: Hashable & Sendable, Content: View>: View {
    let picked: ID?
    @ViewBuilder let content: (ID?) -> Content
    @State private var lit: ID?
    /// False until the first pick: the highlight is on `picked` itself.
    @State private var following = false

    init(_ picked: ID?, @ViewBuilder content: @escaping (ID?) -> Content) {
        self.picked = picked
        self.content = content
    }

    var body: some View {
        content(following ? lit : picked)
            .onChange(of: picked) { old, new in
                if !following {
                    lit = old
                    following = true
                }
                Task {
                    withAnimation(Motion.selection) { lit = new }
                }
            }
    }
}

/// The list half of a page whose list has no search (Folders, Settings, Upload): its title band, then
/// its rows, which reach the same insets as the lists of Transcripts, Meetings and People.
struct ListColumn<Accessory: View, Rows: View>: View {
    let title: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let rows: Rows
    @Namespace private var selectionSpace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(inset: Metrics.listInset) {
                PageTitle(title)
                Spacer(minLength: Space.small)
                accessory
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    rows
                }
                .selectionHost(selectionSpace)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension ListColumn where Accessory == EmptyView {
    init(title: String, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.accessory = EmptyView()
        self.rows = rows()
    }
}

/// A row of such a list: an icon, a name, and a line under it when there is one to say.
struct PickRow<Icon: View>: View {
    let title: String
    var subtitle: String?
    /// The line under the name says something is wrong.
    var warning = false
    /// Leads to an update that is out.
    var update = false
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        HoverRow(radius: Radius.row, selected: selected, action: action) {
            HStack(spacing: 10) {
                icon()
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    RowName(title, picked: selected).lineLimit(1).updateDot(update)
                    if let subtitle {
                        Text(subtitle)
                            .textRole(.small)
                            .foregroundStyle(warning ? Palette.warning : Palette.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: subtitle == nil ? Metrics.row : Metrics.twoLineRow)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row in a detail that goes somewhere: a meeting saved to a folder, say. Lit under the pointer.
struct LinkRow: View {
    let title: String
    var value = ""
    let action: () -> Void

    var body: some View {
        HoverRow(radius: Radius.row, selected: false, action: action) {
            HStack(spacing: Space.small) {
                Text(title).textRole(.body).lineLimit(1)
                Spacer(minLength: Space.small)
                Text(value).textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(height: Metrics.row)
        }
        .padding(.horizontal, -8)
    }
}

/// What a list or a page shows when it has nothing yet: once, in the middle of the space it has.
struct EmptyState<Action: View>: View {
    let title: String
    let note: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: Space.small) {
            Text(title).textRole(.section)
            Text(note)
                .textRole(.secondary)
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            action
                .padding(.top, Space.small)
        }
        .padding(.horizontal, Metrics.inset)
        .padding(.bottom, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyState where Action == EmptyView {
    init(title: String, note: String) {
        self.title = title
        self.note = note
        self.action = EmptyView()
    }
}

/// The row picked after the picked one is deleted: the one that moved into its place, or the last one.
/// Nil while the picked one is still there.
func rowAfterDeleting<ID: Hashable>(_ picked: ID?, from old: [ID], to new: [ID]) -> ID? {
    guard let picked, !new.contains(picked), let index = old.firstIndex(of: picked) else {
        return nil
    }
    return old[index...].first { new.contains($0) } ?? new.last
}

/// The row above or below the picked one, for ↑ and ↓; it stays put at either end.
func rowBeside<ID: Hashable>(_ picked: ID?, in ids: [ID], _ command: Navigation.Command) -> ID? {
    guard let picked, let index = ids.firstIndex(of: picked) else {
        return ids.first
    }
    let next = command == .previous ? index - 1 : index + 1
    return ids.indices.contains(next) ? ids[next] : picked
}

/// "Notes › Standups": the last two folders of a transcript's or a summary's file. Click shows the file in
/// Finder. A file that can't be found is drawn faint, and a click offers to save it again.
struct FolderLink: View {
    let file: URL
    let recording: Recording.ID
    var saveAgain: (() -> Void)?
    @Environment(Library.self) private var library
    @State private var hovering = false
    @State private var offering = false

    /// Only once Tact has looked for it: it may just have been moved.
    private var missing: Bool {
        library.missingFiles.contains(file.path) && !FileManager.default.fileExists(atPath: file.path)
    }

    var body: some View {
        let missing = missing && saveAgain != nil
        Button {
            if missing {
                offering = true
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        } label: {
            HeaderChip(symbol: "folder", title: file.deletingLastPathComponent().pathComponents.filter { $0 != "/" }.suffix(2)
                .joined(separator: " › "), lit: hovering || offering)
                .foregroundStyle(missing ? Palette.dim : Palette.secondary)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(missing ? "" : tr("Show in Finder", "Finder에서 보기"))
        .accessibilityHint(missing ? tr("Save again", "다시 저장") : tr("Show in Finder", "Finder에서 보기"))
        .tactMenu(isPresented: $offering, width: 160) { _ in
            MenuRow(tr("Save again", "다시 저장")) {
                Task {
                    // It may have turned up since: then there is nothing to save again.
                    await library.findFiles(of: recording, fresh: true)
                    // `missing` alone is from when the menu opened.
                    if self.missing {
                        saveAgain?()
                    }
                }
            }
        }
    }
}

/// Follows the open transcript's files when they were renamed or moved, in Obsidian, Finder or by a git
/// pull: as it opens, and when Tact comes back to the front with it open.
private struct FindsFiles: ViewModifier {
    let id: Recording.ID
    @Environment(Library.self) private var library

    func body(content: Content) -> some View {
        content
            .task(id: id) { await library.findFiles(of: id) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await library.findFiles(of: id) }
            }
    }
}

extension View {
    func findsFiles(of id: Recording.ID) -> some View {
        modifier(FindsFiles(id: id))
    }
}

/// A row's name in a list or the sidebar: medium while picked (semibold read too heavy). The weight
/// changes at once while the highlight slides: a weight that fades leaves two copies of the name
/// half-drawn, and the row being left went 20 % dimmer for a moment, which read as a flicker. Heavier
/// letters are wider, so the picked name is drawn a little tighter to keep the width of the regular
/// name: otherwise it grows to the right when picked and its letters seem to jump.
struct RowName: View {
    let text: String
    let picked: Bool

    init(_ text: String, picked: Bool) {
        self.text = text
        self.picked = picked
    }

    var body: some View {
        Text(text)
            .font(.system(size: TextRole.body.size, weight: picked ? .medium : .regular))
            .tracking(picked ? NameWidth.squeeze(text) : 0)
            // The weight swaps at once, but the name still moves with its row: dropping the whole
            // animation left names behind while their avatars slid, after a delete.
            .contentTransition(.identity)
    }
}

/// How much tighter each letter of a medium name is drawn so it is as wide as the regular one.
@MainActor
private enum NameWidth {
    private static var known: [String: CGFloat] = [:]

    static func squeeze(_ text: String) -> CGFloat {
        if let value = known[text] { return value }
        let size = TextRole.body.size
        func width(_ weight: NSFont.Weight) -> CGFloat {
            let font = NSFont.systemFont(ofSize: size, weight: weight)
            return NSAttributedString(string: text, attributes: [.font: font]).size().width
        }
        let value = min(0, (width(.regular) - width(.medium)) / CGFloat(max(text.count, 1)))
        if known.count > 1_000 { known.removeAll() }
        known[text] = value
        return value
    }
}

extension View {
    /// The ring a field gets while typing goes into it. A field set on a tile has no border of its
    /// own, so without it Tab moves the cursor somewhere nobody can see.
    func focusRing(_ on: Bool, radius: CGFloat = Radius.control) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                .opacity(on ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}

/// A list row that highlights under the pointer and while selected.
struct HoverRow<Content: View>: View {
    let radius: CGFloat
    let selected: Bool
    let action: () -> Void
    /// Built when the row is, not in `body`: SwiftUI can take two closures for the same one and keep
    /// showing the old content (a row moved under a day's heading kept its date).
    let content: Content
    @State private var hovering = false

    init(radius: CGFloat, selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.selected = selected
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            content
                .background { RowBackground(selected: selected, hovering: hovering, color: Palette.tile, radius: radius) }
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: radius))
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        // Under the other rows, so the highlight doesn't cover the names it slides past.
        .zIndex(selected ? -1 : 0)
    }
}

/// A row's background: the picked one's, which moves from row to row, or the pointer's.
struct RowBackground: View {
    let selected: Bool
    let hovering: Bool
    let color: Color
    let radius: CGFloat

    var body: some View {
        if selected {
            SelectionBackground(color, radius: radius)
                .transition(.identity)
        } else {
            RoundedRectangle(cornerRadius: radius).fill(hovering ? Palette.rowHover : .clear)
        }
    }
}
