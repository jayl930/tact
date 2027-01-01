import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// The search and the list of people that say who a speaker is, or who says some of their lines. It is a part
/// of a menu, and does the picking itself, so naming someone works the same wherever it is shown.
struct SpeakerPeople: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Deletions.self) private var deletions
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(\.closeMenu) private var closeMenu
    let recording: Recording
    let result: MeetingResult
    let group: SpeakerGroup
    /// The lines the pick is for. Nil: the whole speaker.
    var lines: [Int]?
    /// The room it may take, everything in it included.
    let height: CGFloat
    /// Keeps the menu it is in open after a pick.
    var stays = false
    /// After someone was picked or added.
    var picked: () -> Void = {}
    @State private var query = ""
    /// Typing the name of someone new.
    @State private var naming = false

    /// The height it wants: the search, the new person and four people.
    static let room: CGFloat = 6 * Metrics.control + 2 * divider
    /// A `MenuDivider` with the room around it.
    static let divider: CGFloat = Space.tight * 2 + 1

    private var person: Person? { group.personID.flatMap(library.person) }
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var languageName: String { Languages.name(recording.language) }
    private var onlyHere: Bool { lines != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            people
        }
    }

    // MARK: Who it is

    /// The search and the new name are two fields, so the new one takes the keyboard as it appears.
    @ViewBuilder
    private var people: some View {
        if naming {
            MenuSearchRow(hint: tr("Name", "이름 입력"), text: $query, symbol: "person", caretAtOnce: true, submit: submit)
        } else {
            let candidates = self.candidates
            let matches = candidates.matching(typed)
            let taken = library.person(named: typed) != nil
            MenuSearchRow(hint: tr("Who is this?", "이름 검색"), text: $query, submit: submit)
            MenuDivider()
            Group {
                if matches.isEmpty {
                    Text(nobody)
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
            .frame(height: listHeight(for: candidates.all.count) + (taken ? Metrics.control + Self.divider : 0))
            if !taken {
                MenuDivider()
                newPersonRow(lit: !typed.isEmpty && matches.isEmpty)
            }
        }
    }

    /// Room for everyone there is to pick, two rows at least, as far as the height allows. It stays while
    /// typing, so the menu doesn't jump.
    private func listHeight(for count: Int) -> CGFloat {
        // The search and the new person, each with a divider.
        let around = 2 * (Metrics.control + Self.divider)
        return min(CGFloat(max(count, 2)) * Metrics.control, 210, max(Metrics.control, height - around))
    }

    private func row(_ candidate: SpeakerCandidate, first: Bool) -> some View {
        let current = isCurrent(candidate.id)
        return MenuRow(title: candidate.name, trailing: current ? "checkmark" : nil, stays: stays, typed: typed,
                       lit: first && !typed.isEmpty) {
            if current, !onlyHere {
                name(as: nil)
                picked()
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
        .help(current && !onlyHere ? tr("Click to unassign this speaker", "이름 해제") : "")
    }

    private func newPersonRow(lit: Bool) -> some View {
        let title = typed.isEmpty ? tr("New person", "새로 추가") : tr("New person \"\(typed)\"", "\"\(typed)\" 추가")
        return MenuRow(title: title, muted: typed.isEmpty, stays: stays || typed.isEmpty, lit: lit) {
            if typed.isEmpty {
                naming = true
            } else {
                addPerson()
            }
        } icon: {
            Image(systemName: "plus").font(.system(size: 10, weight: .medium)).frame(width: 18)
        }
    }

    private func isCurrent(_ owner: LineOwner) -> Bool {
        person.map { owner == .person($0.id) } ?? false
    }

    private var candidates: SpeakerCandidates {
        SpeakerCandidates(for: group, forLines: onlyHere, in: result, people: library.peopleByRecentMeeting, language: .current)
    }

    /// Why the list is empty.
    private var nobody: String {
        guard typed.isEmpty else {
            return tr("No one with that name yet", "일치하는 이름이 없어요")
        }
        return library.people.isEmpty ? tr("No one else available", "등록된 사람이 없어요")
            : tr("No one else to add", "더 등록된 사람이 없어요")
    }

    // MARK: Picking

    /// Return picks the first match, or adds the name when nobody has it.
    private func submit() {
        guard !typed.isEmpty else {
            return
        }
        if !stays {
            closeMenu?()
        }
        if !naming, let first = candidates.matching(typed).first {
            pick(first.id)
        } else {
            addPerson()
        }
    }

    /// A name someone already has picks that person: two people never share a name.
    private func addPerson() {
        if let existing = library.person(named: typed) {
            pick(.person(existing.id))
            return
        }
        do {
            pick(.person(try library.addPerson(named: typed).id))
        } catch {
            SaveTrouble.tell(error)
        }
    }

    private func pick(_ owner: LineOwner) {
        if let lines {
            // One segment says little about a voice, so nothing is learned from it.
            if !isCurrent(owner) {
                deletions.change(recording.id, .speaker) {
                    try queue.reassign(recording.id, lines: lines, to: owner, languageName: languageName)
                    if let old = group.personID {
                        teacher.linesTaken(from: old, in: recording.id)
                    }
                }
            }
        } else if case .person(let person) = owner {
            name(as: person)
        }
        picked()
    }

    /// Names the whole speaker. Nil makes it an unknown one again.
    private func name(as new: Person.ID?) {
        deletions.change(recording.id, .speaker) {
            try queue.relabel(recording.id, speaker: group.main.index, as: new, languageName: languageName)
            teacher.named(group.main.index, in: recording.id, insteadOf: group.personID)
        }
    }
}
