import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// One speaker above the transcript. A click opens the menu of what can be done with them. While only their
/// words are shown the chip is filled, and its × shows everything again.
struct SpeakerChip: View {
    let person: Person?
    let name: String
    let number: Int
    /// Seconds they spoke: the chips are in that order, and the tooltip says it.
    var talkTime: Double = 0
    /// Their menu is open.
    var open = false
    /// Only their words are shown.
    var picked = false
    /// Only someone else's are.
    var dimmed = false
    let action: () -> Void
    /// Shows everything again.
    var clear: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 6) {
                    SpeakerAvatar(person: person, number: number, size: 16, background: Palette.off, foreground: Palette.text)
                    Text(name)
                        .textRole(.secondary)
                        .foregroundStyle(picked ? Palette.buttonForeground : person == nil ? Palette.secondary : Palette.text)
                        .lineLimit(1)
                        .contentTransition(.identity)
                    if !picked {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(Palette.secondary)
                            .rotationEffect(.degrees(open ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 4)
                .padding(.trailing, picked ? 0 : 8)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Self.spoke(talkTime))
            .accessibilityHint(person == nil ? tr("Choose person", "사람 선택") : tr("Change person", "다른 사람으로 바꾸기"))
            .accessibilityAddTraits(picked ? .isSelected : [])
            if picked {
                Button(action: clear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Palette.buttonForeground)
                        .frame(width: 22, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Show everything", "전체 보기"))
                .accessibilityLabel(tr("Show everything", "전체 보기"))
            }
        }
        .background(picked ? Palette.buttonBackground : open ? Palette.rowHover : Palette.tile, in: Capsule())
        .overlay(Capsule(style: .circular).inset(by: -1.5).strokeBorder(open ? Palette.outline : .clear, lineWidth: 1.5))
        .opacity(dimmed && !hovering && !open ? 0.55 : 1)
        .animation(Motion.swap, value: open)
        .tracksHover($hovering)
    }

    /// "12 min": why the one who spoke most comes first.
    static func spoke(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 1 ? tr("Under 1 min", "1분 미만") : tr("\(minutes) min", "\(minutes)분 말함")
    }
}

/// A person's avatar, or a quiet number for a voice without a name.
struct SpeakerAvatar: View {
    let person: Person?
    let number: Int
    let size: CGFloat
    var background = Palette.tile
    var foreground = Palette.secondary

    var body: some View {
        if let person {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: size, ring: .clear)
        } else {
            Text("\(number)")
                .font(.system(size: size * (size < 24 ? 0.5 : 0.39), weight: .medium))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(background, in: Circle())
                .accessibilityHidden(true)
        }
    }
}

/// Opens under a name above the transcript. Someone named: change who it is, or learn their voice from here.
/// Nobody yet: pick who it is. For both: show only what they say.
struct SpeakerMenu: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Deletions.self) private var deletions
    @Environment(VoiceTeacher.self) private var teacher
    let recording: Recording
    let result: MeetingResult
    let group: SpeakerGroup
    let height: CGFloat
    /// Only their words are shown.
    let picked: Bool
    /// Shows only their words, or everything again.
    let pick: () -> Void
    @State private var changing = false

    static let width: CGFloat = 220
    /// The height it wants under what it opens from. With less it opens upward, if there is more room there.
    static let room: CGFloat = SpeakerPeople.room + SpeakerPeople.divider + 2 * Metrics.control + edges
    /// Over and under the rows, together with what the menu's panel adds.
    fileprivate static let edges: CGFloat = 10

    private var person: Person? { group.personID.flatMap(library.person) }
    private var splits: Bool { !group.others.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let person, !changing {
                MenuRow(title: tr("Change person", "다른 사람으로 바꾸기"), trailing: "chevron.right") { changing = true } icon: {
                    MenuSymbol("pencil")
                }
                if !recording.audioDeleted {
                    learnRow(person)
                }
                splitRow
                pickRow
            } else {
                SpeakerPeople(recording: recording, result: result, group: group, height: height - around)
                if person == nil {
                    MenuDivider()
                    splitRow
                    pickRow
                }
            }
        }
        // The panel around it has the rest.
        .padding(Self.edges / 2 - Space.tight)
    }

    /// What is around the list of people.
    private var around: CGFloat {
        person == nil ? Self.edges + SpeakerPeople.divider + CGFloat(splits ? 2 : 1) * Metrics.control : Self.edges
    }

    @ViewBuilder private var splitRow: some View {
        if splits {
            MenuRow(title: tr("Split combined voices", "목소리 다시 나누기")) {
                deletions.change(recording.id, .split) {
                    try queue.split(recording.id, speaker: group.main.index, languageName: Languages.name(recording.language))
                    teacher.wasSplit(group, in: recording.id)
                }
            } icon: {
                MenuSymbol("arrow.triangle.branch")
            }
        }
    }

    private var pickRow: some View {
        MenuRow(title: picked ? tr("Show everything", "전체 보기") : tr("Show only this person", "이 사람만 보기"), action: pick) {
            MenuSymbol("line.3.horizontal.decrease")
        }
    }

    private func learnRow(_ person: Person) -> some View {
        let learning = SpeakerLearning(group, as: person.id, in: recording, result: result, library: library, teacher: teacher)
        return MenuRow(title: learning.title, muted: learning.muted, stays: true) {
            learning.learn(from: recording, teacher: teacher)
        } icon: {
            Image(systemName: learning.symbol).textRole(.small).symbolSwap(learning.learned).frame(width: 14)
        }
        .disabled(learning.muted)
        .help(SpeakerLearning.help)
    }
}

/// Opens from the icon or the name left of a line: says who it is, for everything they said or for this segment.
struct LineMenu: View {
    @Environment(Library.self) private var library
    let recording: Recording
    let result: MeetingResult
    let group: SpeakerGroup
    /// The lines of the paragraph it was opened from.
    let lines: [Int]
    let height: CGFloat
    /// What the people are listed for. Nil: not picked yet.
    @State private var scope: Scope?

    private enum Scope {
        case speaker
        case segment
    }

    static let width = SpeakerMenu.width
    /// The people's, also while its two rows are shown: the menu stays on its side when they come.
    static let room: CGFloat = SpeakerPeople.room + SpeakerMenu.edges

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let scope {
                SpeakerPeople(recording: recording, result: result, group: group, lines: scope == .segment ? lines : nil,
                              height: height - SpeakerMenu.edges)
            } else {
                MenuRow(title: named ? tr("Change person", "다른 사람으로 바꾸기") : tr("Choose person", "사람 선택"),
                        trailing: "chevron.right") { scope = .speaker } icon: {
                    MenuSymbol("pencil")
                }
                MenuRow(title: tr("Change this segment only", "이 구간만 바꾸기"), trailing: "chevron.right") { scope = .segment } icon: {
                    MenuSymbol("text.alignleft")
                }
            }
        }
        .padding(SpeakerMenu.edges / 2 - Space.tight)
    }

    private var named: Bool { group.personID.flatMap(library.person) != nil }
}

/// The symbol at the start of a row in these menus.
private struct MenuSymbol: View {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    var body: some View {
        Image(systemName: name).textRole(.small).frame(width: 14)
    }
}

/// Chips kept to one line: the ones that don't fit are counted in a "+2" that shows them all.
struct OneLineChips<Item: Hashable, Chip: View>: View {
    let items: [Item]
    var spacing: CGFloat = 6
    /// A chip that is always shown, whichever fit.
    var keeping: Item?
    /// The chip whose menu is open.
    var open: Item?
    /// That chip isn't among the shown ones any more, and its menu went with it.
    var left: () -> Void = {}
    /// A chip; `measuring` is true for the hidden copy that is only measured, which must not anchor a menu.
    @ViewBuilder let chip: (_ item: Item, _ measuring: Bool) -> Chip
    @State private var widths: [Item: CGFloat] = [:]
    @State private var available: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        let fitting = fitting
        let more = expanded ? 0 : items.count - fitting.count
        let gone = open.map { !(more > 0 ? fitting : items).contains($0) } ?? false
        Group {
            if more > 0 {
                HStack(spacing: spacing) {
                    ForEach(fitting, id: \.self) { chip($0, false) }
                    Button { withAnimation(Motion.expand) { expanded = true } } label: {
                        Text(verbatim: "+\(more)")
                            .textRole(.secondary)
                            .foregroundStyle(Palette.secondary)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Palette.tile, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(tr("Show \(more) more", "\(more)명 더 보기"))
                }
            } else {
                FlowLayout(spacing: spacing) {
                    ForEach(items, id: \.self) { chip($0, false) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Esc folds the chips shown in full back into the "+2", but closes an open menu first.
        .onEscape(expanded && open == nil && fitting.count < items.count) { withAnimation(Motion.expand) { expanded = false } }
        .onChange(of: gone) { _, now in
            if now {
                left()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
        .background(alignment: .topLeading) {
            HStack(spacing: spacing) {
                ForEach(items, id: \.self) { item in
                    chip(item, true)
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[item] = $0 }
                }
            }
            .fixedSize()
            .hidden()
            .accessibilityHidden(true)
        }
    }

    /// The chips that fit before the "+N", leaving it room.
    private var fitting: [Item] {
        ChipFit.shown(items.map { widths[$0] ?? 0 }, in: available, spacing: spacing, more: 40,
                      keeping: keeping.flatMap { items.firstIndex(of: $0) })
            .map { items[$0] }
    }
}
