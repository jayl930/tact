import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// One speaker above the transcript. Click opens the menu to say who it is.
struct SpeakerChip: View {
    let person: Person?
    let name: String
    let number: Int
    /// Seconds they spoke: the chips are in that order, and the tooltip says it.
    var talkTime: Double = 0
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                SpeakerAvatar(person: person, number: number, size: 16, background: Palette.off, foreground: Palette.text)
                Text(name)
                    .textRole(.secondary)
                    .foregroundStyle(person == nil ? Palette.secondary : Palette.text)
                    .lineLimit(1)
                    .contentTransition(.identity)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Palette.secondary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(height: 24)
            .background(open ? Palette.rowHover : Palette.tile, in: Capsule())
            .overlay(Capsule(style: .circular).inset(by: -1.5).strokeBorder(open ? Palette.outline : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.swap, value: open)
        .help(Self.spoke(talkTime))
        .accessibilityHint(person == nil
            ? tr("Assign speaker", "참여자 선택")
            : tr("Change speaker or learn voice", "참여자 변경 또는 목소리 학습"))
    }

    /// "Spoke 12 min": why the one who spoke most comes first.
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

/// Opens under a speaker's chip. Someone named: change who it is, or learn their voice from here.
/// Nobody yet: pick who it is.
struct SpeakerMenu: View {
    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    let recording: Recording
    let result: MeetingResult
    let group: SpeakerGroup
    let height: CGFloat
    /// Nil makes it an unknown speaker again.
    let pick: (UUID?) -> Void
    /// Takes voices apart that are shown as this one speaker.
    let split: () -> Void
    @State private var changing = false
    @State private var unclear = false
    /// The engine stopped, so it is worth another try.
    @State private var failed = false
    @State private var query = ""
    /// Typing the name of someone new.
    @State private var naming = false

    private var person: Person? { group.personID.flatMap(library.person) }
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let person, !changing {
                MenuRow(title: tr("Change person", "다른 사람으로 변경"), trailing: "chevron.right") { changing = true } icon: {
                    Image(systemName: "pencil").textRole(.small).frame(width: 14)
                }
                if !recording.audioDeleted {
                    learnRow(person)
                }
                splitRow
            } else {
                people
                if person == nil {
                    splitRow
                }
            }
        }
        .padding(5)
    }

    @ViewBuilder
    private var splitRow: some View {
        if !group.others.isEmpty {
            MenuRow(title: tr("Split combined voices", "합친 목소리 나누기")) { split() } icon: {
                Image(systemName: "arrow.triangle.branch").textRole(.small).frame(width: 14)
            }
        }
    }

    // MARK: Who it is

    /// The search and the new name are two fields, so the new one takes the keyboard as it appears.
    @ViewBuilder
    private var people: some View {
        if naming {
            MenuSearchRow(hint: tr("Name", "이름"), text: $query, symbol: "person", caretAtOnce: true, submit: submit)
        } else {
            let matches = matches
            let taken = library.person(named: typed) != nil
            MenuSearchRow(hint: tr("Who is this?", "참여자 검색"), text: $query, submit: submit)
            MenuDivider()
            Group {
                if matches.isEmpty {
                    Text(typed.isEmpty ? tr("No one else available", "선택할 수 있는 사람이 없어요") : tr("No one with that name yet", "등록되지 않은 이름이에요"))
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
            .frame(height: listHeight + (taken ? Metrics.control + Space.tight * 2 + 1 : 0))
            if !taken {
                MenuDivider()
                newPersonRow(lit: !typed.isEmpty && matches.isEmpty)
            }
        }
    }

    /// Room for everyone there is to pick, two rows at least. It stays while typing, so the menu doesn't
    /// jump. The 84 is what is around the list: the search, the new person, two dividers and the padding.
    private var listHeight: CGFloat {
        min(CGFloat(max(candidates.count, 2)) * Metrics.control, 210, max(60, height - 84))
    }

    private func row(_ candidate: Person, first: Bool) -> some View {
        let current = candidate.id == person?.id
        return MenuRow(title: candidate.name, trailing: current ? "checkmark" : nil, typed: typed, lit: first && !typed.isEmpty) {
            pick(current ? nil : candidate.id)
        } icon: {
            Avatar(initial: candidate.initial, color: Palette.person(candidate.colorIndex), size: 18, ring: .clear)
        }
        .help(current ? tr("Click to unassign this speaker", "클릭하면 이름 지정을 해제해요") : "")
        .accessibilityAddTraits(current ? .isSelected : [])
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

    /// Who there is to pick with nothing typed: who it is now, then everyone who isn't another speaker
    /// here, by their last meeting.
    private var candidates: [Person] {
        let others = Set(result.speakers.filter { !group.contains($0.index) }.compactMap(\.personID))
        let people = library.peopleByRecentMeeting
        return people.filter { $0.id == person?.id } + people.filter { $0.id != person?.id && !others.contains($0.id) }
    }

    /// Searching finds the other speakers too, for a voice that was split in two.
    private var matches: [Person] {
        typed.isEmpty ? candidates : library.peopleByRecentMeeting.filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }

    /// Return picks the first match, or adds the name when nobody has it.
    private func submit() {
        guard !typed.isEmpty else {
            return
        }
        if !naming, let first = matches.first {
            pick(first.id)
        } else {
            addPerson()
        }
    }

    /// A name someone already has picks that person: two people never share a name.
    private func addPerson() {
        if let existing = library.person(named: typed) {
            pick(existing.id)
        } else if let person = try? library.addPerson(named: typed) {
            pick(person.id)
        }
    }

    // MARK: Their voice

    private func learnRow(_ person: Person) -> some View {
        let learned = library.learnedVoice(of: person.id, from: recording.id)
        let speaker = teacher.clearest(of: group, in: result)
        let learning = teacher.isLearning(recording.id, speaker: speaker)
        let tooUnclear = !learned && (unclear || !teacher.canLearn(from: recording, speaker: speaker))
        let title = learned ? tr("Voice learned", "학습 완료")
            : learning ? tr("Learning…", "학습 중…")
            : tooUnclear ? tr("Not enough clear audio", "선명한 음성이 부족해요")
            : failed ? tr("Learning failed · Try again", "학습 실패 · 다시 시도")
            : tr("Learn voice", "목소리 학습")
        return MenuRow(title: title, muted: learned || tooUnclear || learning, stays: true) {
            Task {
                do {
                    unclear = try await teacher.learnAll(from: recording, speaker: speaker, person: person.id) == .unclear
                    failed = false
                } catch is CancellationError {
                    // Already learning from this speaker.
                } catch {
                    failed = error as? EngineError == .crashed
                    unclear = !failed
                }
            }
        } icon: {
            Image(systemName: learned ? "checkmark" : "waveform").textRole(.small).symbolSwap(learned).frame(width: 14)
        }
        .disabled(learned || tooUnclear || learning)
        .help(tr("Learns this speaker's voice from clear audio segments.", "이 참여자의 선명한 음성 구간으로 목소리를 학습해요."))
    }
}

/// Chips kept to one line: the ones that don't fit are counted in a "+2" that shows them all.
struct OneLineChips<Item: Hashable, Chip: View>: View {
    let items: [Item]
    var spacing: CGFloat = 6
    /// A chip; `measuring` is true for the hidden copy that is only measured, which must not anchor a menu.
    @ViewBuilder let chip: (_ item: Item, _ measuring: Bool) -> Chip
    @State private var widths: [Item: CGFloat] = [:]
    @State private var available: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        let count = expanded ? items.count : fitting
        Group {
            if count < items.count {
                HStack(spacing: spacing) {
                    ForEach(items.prefix(count), id: \.self) { chip($0, false) }
                    Button { withAnimation(Motion.expand) { expanded = true } } label: {
                        Text(verbatim: "+\(items.count - count)")
                            .textRole(.secondary)
                            .foregroundStyle(Palette.secondary)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Palette.tile, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(tr("Show \(items.count - count) more", "\(items.count - count)명 더 보기"))
                }
            } else {
                FlowLayout(spacing: spacing) {
                    ForEach(items, id: \.self) { chip($0, false) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Esc folds the chips shown in full back into the "+2".
        .onEscape(expanded && fitting < items.count) { withAnimation(Motion.expand) { expanded = false } }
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

    /// How many chips fit before the "+N", leaving it room; at least one.
    private var fitting: Int {
        guard available > 0 else {
            return items.count
        }
        let more: CGFloat = 40
        var used: CGFloat = 0
        for (index, item) in items.enumerated() {
            let width = widths[item] ?? 0
            let room = index == items.count - 1 ? 0 : spacing + more
            if used + width + room > available {
                return max(index, 1)
            }
            used += width + spacing
        }
        return items.count
    }
}
