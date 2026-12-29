import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// One speaker above the transcript. A click shows only what they say, and another one everything again.
struct SpeakerChip: View {
    let person: Person?
    let name: String
    let number: Int
    /// Seconds they spoke: the chips are in that order, and the tooltip says it.
    var talkTime: Double = 0
    /// Only their words are shown.
    var picked = false
    /// Someone else is picked.
    var dimmed = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                SpeakerAvatar(person: person, number: number, size: 16, background: Palette.off, foreground: Palette.text)
                Text(name)
                    .textRole(.secondary)
                    .foregroundStyle(picked ? Palette.buttonForeground : person == nil ? Palette.secondary : Palette.text)
                    .lineLimit(1)
                    .contentTransition(.identity)
                if picked {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Palette.buttonForeground)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(height: 24)
            .background(picked ? Palette.buttonBackground : Palette.tile, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(dimmed && !hovering ? 0.55 : 1)
        .tracksHover($hovering)
        .help("\(hint) · \(Self.spoke(talkTime))")
        .accessibilityHint(hint)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var hint: String {
        guard !picked else {
            return tr("Show everything", "전체 대화 보기")
        }
        return tr("Show only what \(name) said", person == nil ? "\(name)의 말만 보기" : "\(name) 님의 말만 보기")
    }

    /// "12 min": why the one who spoke most comes first.
    static func spoke(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 1 ? tr("Under 1 min", "1분 미만 발언") : tr("\(minutes) min", "\(minutes)분 발언")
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

/// Says who a speaker is. It opens from the name left of a line, where it can also be about that segment
/// only, and from the row of people over the transcript.
struct SpeakerMenu: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(\.closeMenu) private var closeMenu
    let recording: Recording
    let result: MeetingResult
    let group: SpeakerGroup
    /// The lines of the paragraph it was opened from. None from the row of people, which is about the speaker.
    var lines: [Int]?
    let height: CGFloat
    /// The pick is for this segment alone.
    @State private var onlyHere = false
    /// How often that choice was clicked: each click takes the keyboard from the search.
    @State private var scopeClicks = 0
    @State private var tries = LearnTries()
    @State private var query = ""
    /// Typing the name of someone new.
    @State private var naming = false

    static let width: CGFloat = 220
    /// The height it wants under what it opens from: all of its rows, and four people. With less it opens upward,
    /// if there is more room there.
    static let room: CGFloat = scopeHeight + 8 * Metrics.control + 3 * divider + edges
    /// The choice at the top with the room around it.
    private static let scopeHeight: CGFloat = 33
    /// A `MenuDivider` with the room around it.
    private static let divider: CGFloat = Space.tight * 2 + 1
    /// Over and under the rows, together with what the menu's panel adds.
    private static let edges: CGFloat = 10

    private var person: Person? { group.personID.flatMap(library.person) }
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var languageName: String { Languages.name(recording.language) }
    /// A speaker nobody named is named as a whole.
    private var choosesScope: Bool { lines != nil && person != nil }
    private var learns: Bool { lines != nil && person != nil && !onlyHere && !recording.audioDeleted }
    private var splits: Bool { !group.others.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if choosesScope {
                Segmented(selection: scope, options: [false, true], track: Palette.menuTrack, thumb: Palette.menuThumb,
                          height: 22, fontSize: 11.5, fills: true) {
                    $0 ? tr("This segment only", "이 구간만") : tr("All segments", "모든 구간")
                }
                .padding(.horizontal, 3)
                .frame(height: Self.scopeHeight)
            }
            people
            if person != nil, learns || splits {
                MenuDivider()
            }
            if learns, let person {
                learnRow(person)
            }
            if splits {
                splitRow
            }
        }
        // The panel around it has the rest.
        .padding(Self.edges / 2 - Space.tight)
    }

    /// A click on what is already picked counts too.
    private var scope: Binding<Bool> {
        Binding { onlyHere } set: { now in
            onlyHere = now
            scopeClicks += 1
        }
    }

    private var splitRow: some View {
        MenuRow(title: tr("Split combined voices", "합친 목소리 나누기")) {
            _ = try? queue.split(recording.id, speaker: group.main.index, languageName: languageName)
        } icon: {
            Image(systemName: "arrow.triangle.branch").textRole(.small).frame(width: 14)
        }
    }

    private func learnRow(_ person: Person) -> some View {
        let learning = SpeakerLearning(group, as: person.id, in: recording, result: result, library: library, teacher: teacher, tries: tries)
        return MenuRow(title: learning.title, muted: learning.muted, stays: true) {
            learning.learn(from: recording, teacher: teacher, tries: tries)
        } icon: {
            Image(systemName: learning.symbol).textRole(.small).symbolSwap(learning.learned).frame(width: 14)
        }
        .disabled(learning.muted)
        .help(SpeakerLearning.help)
    }

    // MARK: Who it is

    /// The search and the new name are two fields, so the new one takes the keyboard as it appears.
    @ViewBuilder
    private var people: some View {
        if naming {
            MenuSearchRow(hint: tr("Name", "이름"), text: $query, symbol: "person", caretAtOnce: true, clicks: scopeClicks, submit: submit)
        } else {
            let candidates = self.candidates
            let matches = typed.isEmpty ? candidates : self.matches
            let taken = library.person(named: typed) != nil
            MenuSearchRow(hint: tr("Who is this?", "참여자 검색"), text: $query, clicks: scopeClicks, submit: submit)
            MenuDivider()
            Group {
                if matches.isEmpty {
                    Text(typed.isEmpty ? tr("No one else available", "선택할 수 있는 사람이 없어요")
                        : tr("No one with that name yet", "등록되지 않은 이름이에요"))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(matches) { candidate in
                                row(candidate, first: candidate.id == matches.first?.id)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            // With no one new to add, the list takes the room of that row and its divider.
            .frame(height: listHeight(for: candidates.count) + (taken ? Metrics.control + Self.divider : 0))
            if !taken {
                MenuDivider()
                newPersonRow(lit: !typed.isEmpty && matches.isEmpty)
            }
        }
    }

    /// Room for everyone there is to pick, two rows at least, as far as the menu's height allows. It stays
    /// while typing, so the menu doesn't jump.
    private func listHeight(for count: Int) -> CGFloat {
        let below = (learns ? 1 : 0) + (splits ? 1 : 0)
        // The search and the new person, each with a divider, and the rows under them.
        let rows = CGFloat(2 + below) * Metrics.control
        let dividers = CGFloat(person != nil && below > 0 ? 3 : 2) * Self.divider
        let around = rows + dividers + Self.edges + (choosesScope ? Self.scopeHeight : 0)
        return min(CGFloat(max(count, 2)) * Metrics.control, 210, max(Metrics.control, height - around))
    }

    private func row(_ candidate: Candidate, first: Bool) -> some View {
        let current = isCurrent(candidate.id)
        return MenuRow(title: candidate.name, trailing: current ? "checkmark" : nil, typed: typed, lit: first && !typed.isEmpty) {
            if current, !onlyHere {
                name(as: nil)
            } else {
                pick(candidate.id)
            }
        } icon: {
            switch candidate {
            case .person(let person):
                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 18, ring: .clear)
            case .voice(_, let number, _):
                SpeakerAvatar(person: nil, number: number, size: 18)
            }
        }
        .help(current && !onlyHere ? tr("Click to unassign this speaker", "클릭하면 이름 지정을 해제해요") : "")
    }

    private func newPersonRow(lit: Bool) -> some View {
        let title = typed.isEmpty ? tr("New person", "새 사람") : tr("New person \"\(typed)\"", "새 사람 \"\(typed)\"")
        return MenuRow(title: title, muted: typed.isEmpty, stays: typed.isEmpty, lit: lit) {
            if typed.isEmpty {
                naming = true
            } else {
                addPerson()
            }
        } icon: {
            Image(systemName: "plus").font(.system(size: 10, weight: .medium)).frame(width: 18)
        }
    }

    // MARK: Who there is to pick

    /// Someone to pick: a person, or for one segment also a speaker of the transcript nobody named.
    private enum Candidate: Identifiable {
        case person(Person)
        case voice(Int, number: Int, name: String)

        var id: LineOwner {
            switch self {
            case .person(let person): .person(person.id)
            case .voice(let speaker, _, _): .speaker(speaker)
            }
        }

        var name: String {
            switch self {
            case .person(let person): person.name
            case .voice(_, _, let name): name
            }
        }
    }

    private func isCurrent(_ owner: LineOwner) -> Bool {
        person.map { owner == .person($0.id) } ?? false
    }

    private var otherGroups: [SpeakerGroup] {
        result.groups.filter { $0.main.index != group.main.index }
    }

    /// Who there is to pick with nothing typed: who it is now, then everyone by their last meeting. For the
    /// whole speaker that is without the other speakers here. A segment often belongs to one of those, so
    /// for one segment they come first.
    private var candidates: [Candidate] {
        let here = Set(otherGroups.compactMap(\.personID))
        let known = library.peopleByRecentMeeting
        let now = known.filter { $0.id == person?.id }
        let speaking = onlyHere ? otherGroups.compactMap { $0.personID.flatMap(library.person) } : []
        let others = known.filter { $0.id != person?.id && !here.contains($0.id) }
        return (now + speaking).map(Candidate.person) + (onlyHere ? voices : []) + others.map(Candidate.person)
    }

    /// The other speakers here that nobody named.
    private var voices: [Candidate] {
        otherGroups.filter { $0.personID.flatMap(library.person) == nil }.map { other in
            .voice(other.main.index, number: TranscriptRenderer.number(of: other.main, in: result, names: library.names),
                   name: TranscriptRenderer.label(for: other.main, in: result, names: library.names, language: .current))
        }
    }

    /// Searching finds the other speakers too, for a voice that was split in two.
    private var matches: [Candidate] {
        (library.peopleByRecentMeeting.map(Candidate.person) + (onlyHere ? voices : []))
            .filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }

    // MARK: Picking

    /// Return picks the first match, or adds the name when nobody has it.
    private func submit() {
        guard !typed.isEmpty else {
            return
        }
        closeMenu?()
        if !naming, let first = matches.first {
            pick(first.id)
        } else {
            addPerson()
        }
    }

    /// A name someone already has picks that person: two people never share a name.
    private func addPerson() {
        if let existing = library.person(named: typed) {
            pick(.person(existing.id))
        } else if let person = try? library.addPerson(named: typed) {
            pick(.person(person.id))
        }
    }

    private func pick(_ owner: LineOwner) {
        if onlyHere, let lines {
            // One segment says little about a voice, so nothing is learned from it.
            if !isCurrent(owner) {
                _ = try? queue.reassign(recording.id, lines: lines, to: owner, languageName: languageName)
            }
        } else if case .person(let person) = owner {
            name(as: person)
        }
    }

    /// Names the whole speaker. Nil makes it an unknown one again.
    private func name(as new: Person.ID?) {
        let old = group.personID
        guard (try? queue.relabel(recording.id, speaker: group.main.index, as: new, languageName: languageName)) != nil else {
            return
        }
        teacher.named(group.main.index, in: recording.id, insteadOf: old)
    }
}

/// Chips kept to one line: the ones that don't fit are counted in a "+2" that shows them all.
struct OneLineChips<Item: Hashable, Chip: View>: View {
    let items: [Item]
    var spacing: CGFloat = 6
    /// A chip that is always shown, whichever fit.
    var keeping: Item?
    /// A chip; `measuring` is true for the hidden copy that is only measured, which must not anchor a menu.
    @ViewBuilder let chip: (_ item: Item, _ measuring: Bool) -> Chip
    @State private var widths: [Item: CGFloat] = [:]
    @State private var available: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        let fitting = fitting
        let left = expanded ? 0 : items.count - fitting.count
        Group {
            if left > 0 {
                HStack(spacing: spacing) {
                    ForEach(fitting, id: \.self) { chip($0, false) }
                    Button { withAnimation(Motion.expand) { expanded = true } } label: {
                        Text(verbatim: "+\(left)")
                            .textRole(.secondary)
                            .foregroundStyle(Palette.secondary)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Palette.tile, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(tr("Show \(left) more", "\(left)명 더 보기"))
                }
            } else {
                FlowLayout(spacing: spacing) {
                    ForEach(items, id: \.self) { chip($0, false) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Esc folds the chips shown in full back into the "+2".
        .onEscape(expanded && fitting.count < items.count) { withAnimation(Motion.expand) { expanded = false } }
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
