import DesignSystem
import SwiftUI
import TactCore

/// Connections to services that write summaries. The page is in the sidebar only while Settings has
/// plugins on, and it is empty until the user adds one: Tact names no service of its own.
struct PluginsPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    /// The kinds to add are showing over the page.
    @State private var adding = false

    private var selected: Plugin? {
        library.plugins.first { $0.id == navigation.plugin } ?? library.plugins.first
    }

    var body: some View {
        content
            .overlay {
                // Only the panel fades. The page under it changes at once when a plugin is added.
                ZStack {
                    if adding {
                        AddPluginPanel(add: add) { adding = false }
                            .transition(.opacity)
                    }
                }
                .animation(Motion.menuIn, value: adding)
            }
            .onRequest([.new, .previous, .next]) { command in
                if command == .new {
                    adding = true
                } else if !adding {
                    navigation.plugin = rowBeside(selected?.id, in: library.plugins.map(\.id), command)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if library.plugins.isEmpty {
            VStack(spacing: 0) {
                HeaderBand(inset: Metrics.listInset) {
                    PageTitle(Page.plugins.title)
                    Spacer(minLength: Space.small)
                    addButton
                }
                EmptyState(title: tr("No plugins yet", "아직 플러그인이 없어요"),
                           note: tr("Add a plugin to make summaries of your transcripts.", "플러그인을 추가하면 회의록으로 요약을 만들 수 있어요.")) {
                    ActionButton(tr("Add plugin", "플러그인 추가"), systemImage: "plus") { adding = true }
                }
            }
            // Gone at once when the first plugin is added, so it never shows through the list.
            .transition(.identity)
        } else {
            ListDetail {
                ListColumn(title: Page.plugins.title) {
                    addButton
                } rows: {
                    ForEach(library.plugins) { plugin in
                        row(plugin)
                    }
                }
                .animation(Motion.selection, value: selected?.id)
                .animation(Motion.row, value: library.plugins.map(\.id))
            } detail: {
                if let plugin = selected {
                    PluginDetail(plugin: plugin)
                        .id(plugin.id)
                        .transition(Motion.detailTransition)
                }
            }
            .animation(Motion.detail, value: selected?.id)
            // A deleted plugin's place goes to the one below it.
            .onChange(of: library.plugins.map(\.id)) { old, new in
                navigation.plugin = rowAfterDeleting(navigation.plugin ?? old.first, from: old, to: new) ?? navigation.plugin
            }
            .transition(.identity)
        }
    }

    private var addButton: some View {
        ActionButton(tr("Add plugin", "플러그인 추가"), systemImage: "plus", kind: .quiet, iconOnly: true) { adding = true }
    }

    private func row(_ plugin: Plugin) -> some View {
        let on = plugin.id == selected?.id
        return HoverRow(radius: Radius.row, selected: on) {
            navigation.plugin = plugin.id
        } content: {
            HStack(spacing: 10) {
                PluginMark(name: plugin.name)
                VStack(alignment: .leading, spacing: 3) {
                    Text(plugin.name).textRole(.section).lineLimit(1)
                    Text(plugin.kind.title).textRole(.small).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: Metrics.twoLineRow)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A new plugin is named after its kind until the user names it.
    private func add(_ kind: Plugin.Kind) {
        let plugin = Plugin(name: Plugin.freeName(kind.title, among: library.plugins.map(\.name)), kind: kind,
                            position: (library.plugins.map(\.position).max() ?? -1) + 1)
        try? library.save(plugin)
        navigation.plugin = plugin.id
        adding = false
    }
}

extension Plugin.Kind {
    @MainActor var title: String {
        switch self {
        case .api: tr("API connection", "API 직접 연결")
        }
    }

    /// One line in the list of kinds to add.
    @MainActor var note: String {
        switch self {
        case .api:
            tr("Connects any summary API: you set its address, its headers and what is sent.",
               "주소, 헤더, 보낼 글을 직접 정해서 어떤 요약 API든 연결해요.")
        }
    }

    var symbol: String {
        switch self {
        case .api: "curlybraces"
        }
    }

    /// It can send a transcript to another computer, which the list of kinds says before one is added.
    var leavesTheMac: Bool {
        switch self {
        case .api: true
        }
    }
}

/// A plugin's mark: the first letter of its name on a rounded square, where a person has a round one.
struct PluginMark: View {
    let name: String
    var size: CGFloat = Metrics.rowAvatar

    var body: some View {
        Text(name.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: (size * 0.46).rounded(), weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .frame(width: size, height: size)
            .background(Palette.control, in: RoundedRectangle(cornerRadius: (size * 0.28).rounded(), style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The kinds of plugin Tact can connect, over the dimmed page. Esc, × and a click beside it close it.
private struct AddPluginPanel: View {
    let add: (Plugin.Kind) -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Button(action: close) {
                Color.black.opacity(scheme == .dark ? 0.45 : 0.2).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            panel
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, 64)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.small) {
                Text(tr("Add plugin", "플러그인 추가"))
                    .textRole(.section)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.small)
                ActionButton(tr("Close", "닫기"), systemImage: "xmark", kind: .quiet, iconOnly: true, action: close)
            }
            .padding(.leading, Space.standard)
            .padding(.trailing, Space.small)
            .frame(height: 48)
            Hairline()
            VStack(spacing: 0) {
                ForEach(Plugin.Kind.allCases, id: \.self) { kind in
                    kindRow(kind)
                }
            }
            .padding(.horizontal, Space.standard)
            .padding(.vertical, Space.small)
        }
        .frame(maxWidth: 480)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .background {
            Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    private func kindRow(_ kind: Plugin.Kind) -> some View {
        HStack(spacing: Space.medium) {
            Image(systemName: kind.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(width: 32, height: 32)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Space.small) {
                    Text(kind.title).textRole(.section)
                    if kind.leavesTheMac {
                        HStack(spacing: 4) {
                            Image(systemName: "cloud")
                                .font(.system(size: 9, weight: .semibold))
                                .accessibilityHidden(true)
                            Text(tr("Outside server", "외부 서버")).textRole(.small)
                        }
                        .foregroundStyle(Palette.warning)
                    }
                }
                Text(kind.note)
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.small)
            ActionButton(tr("Add", "추가")) { add(kind) }
                .accessibilityLabel(tr("Add \(kind.title)", "\(kind.title) 추가"))
        }
        .padding(.vertical, Space.medium)
    }
}

/// One plugin: its name, and what kind of connection it is.
private struct PluginDetail: View {
    @Environment(Library.self) private var library
    let plugin: Plugin
    @State private var renaming = false
    @State private var confirmingDelete = false
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                header
            }
            if confirmingDelete {
                InlineConfirm(question: tr("Delete this plugin?", "이 플러그인을 삭제할까요?"),
                              cancel: { confirmingDelete = false }, confirm: { try? library.delete(plugin) })
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                DetailSection(title: tr("Connection", "연결"), rule: false) {
                    HStack(spacing: Space.medium) {
                        Text(tr("Kind", "종류")).textRole(.body)
                        Spacer(minLength: Space.medium)
                        Text(plugin.kind.title).textRole(.secondary).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                    .frame(height: Metrics.formRow)
                }
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .animation(Motion.row, value: confirmingDelete)
        .onRequest([.rename, .delete]) { command in
            if command == .rename {
                renaming = true
            } else {
                confirmingDelete = true
            }
        }
        .onChange(of: renaming) { _, now in
            if now {
                confirmingDelete = false
            }
        }
    }

    /// Mark, name, and the buttons beside it, which shrink to icons before the name is cut.
    private var header: some View {
        HStack(spacing: 6) {
            PluginMark(name: plugin.name, size: Metrics.titleAvatar)
                .padding(.trailing, 6)
            EditableTitle(name: plugin.name, size: TextRole.title.size, editing: $renaming) { name in
                var renamed = plugin
                renamed.name = name
                try? library.update(renamed)
                saved = true
            }
            .layoutPriority(1)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    buttons(compact: false)
                    buttons(compact: true)
                }
                .opacity(confirmingDelete ? 0.5 : 1)
                .fadesIn()
            }
        }
        .frame(minHeight: 28)
    }

    private func buttons(compact: Bool) -> some View {
        SavedInPlace(saved: $saved) {
            HStack(spacing: 6) {
                ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) { renaming = true }
                ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .danger, iconOnly: compact) {
                    confirmingDelete = true
                }
            }
        }
        .fixedSize()
    }
}
