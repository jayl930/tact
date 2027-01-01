import DesignSystem
import SwiftUI
import TactCore

/// Picks a person from the popover's grid of people with a search: who a voice in Teach voices is, or
/// who to add to a group, where it stays open for the next one. Typing a name nobody has yet offers to add them.
struct VoicePersonPicker: View {
    @Environment(Library.self) private var library
    /// Who the voice is now, ringed.
    var current: UUID?
    /// People already given to another voice here: dimmed, still possible.
    var taken: Set<UUID> = []
    /// People not offered at all, like a group's members.
    var excluded: Set<UUID> = []
    /// The search field's hint; "Who is this?" when nil.
    var prompt: String?
    /// The button that closes it; "Cancel" when nil.
    var closeTitle: String?
    let pick: (UUID) -> Void
    let cancel: () -> Void
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                TextField(hint: prompt ?? tr("Who is this?", "이름 검색"), text: $search)
                    .textFieldStyle(.plain)
                    .textRole(.secondary)
                    .takesKeyboard($focused)
                    .onSubmit(pickFirst)
                    .onExitCommand(perform: cancel)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(typed.isEmpty ? .clear : Palette.outline, lineWidth: 1.5))

            // Two rows and their names. More scroll, without a scroll bar. The size stays while typing.
            ScrollView {
                if found.isEmpty {
                    VStack(spacing: 10) {
                        Text(typed.first.map { String($0) } ?? "+")
                            .textRole(.small)
                            .foregroundStyle(Palette.secondary)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
                        Text(nobody)
                            .textRole(.small)
                            .foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 128)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 12) {
                        ForEach(found, content: cell)
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                }
            }
            .scrollIndicators(.never)
            .frame(height: 132)
            .padding(.horizontal, -6)

            HStack(spacing: 8) {
                ActionButton(closeTitle ?? tr("Cancel", "취소"), kind: .quiet, action: cancel)
                Spacer(minLength: 0)
                if !isThere {
                    newButton
                }
            }
        }
        .padding(12)
        // The shadow is the card's alone: on the whole view it fell under every field and face in it too.
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(Palette.tile)
                .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        }
        // Someone was added: the next one is searched for.
        .onChange(of: excluded) { old, new in
            if !new.isSubset(of: old) {
                search = ""
            }
        }
    }

    private var newButton: some View {
        Button(action: addNew) {
            Text(typed.isEmpty ? tr("New person", "새로 추가") : tr("Add “\(typed)”", "\"\(typed)\" 추가"))
                .textRole(.secondary, emphasized: true)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 12)
                .frame(maxWidth: 160)
                .frame(height: 24)
                .foregroundStyle(offerNew ? Palette.buttonForeground : Palette.text)
                .background(offerNew ? Palette.buttonBackground : Palette.control, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .fixedSize()
    }

    private var typed: String { search.trimmingCharacters(in: .whitespaces) }

    private var found: [Person] {
        // "Me" first: the one voice in every meeting, which sorted last fell below the two rows that show.
        let people = library.peopleByRecentMeeting
        return (people.filter(\.isMe) + people.filter { !$0.isMe }).filter {
            !excluded.contains($0.id) && (typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed))
        }
    }

    /// Whoever has just the typed name, whatever its case.
    private var named: Person? { typed.isEmpty ? nil : library.person(named: typed) }

    /// That name is someone's who is there already, so there is nobody to pick and nobody to make.
    private var isThere: Bool { named.map { excluded.contains($0.id) } ?? false }

    /// A typed name that matches nobody is the obvious next step.
    private var offerNew: Bool { !typed.isEmpty && found.isEmpty && !isThere }

    /// Why there are no faces.
    private var nobody: String {
        if isThere {
            return tr("Already added.", "이미 추가된 사람이에요.")
        }
        return library.people.isEmpty ? tr("No one else available", "등록된 사람이 없어요")
            : tr("No one with that name yet", "일치하는 이름이 없어요")
    }

    private func cell(_ person: Person) -> some View {
        let mine = person.id == current
        return Button { pick(person.id) } label: {
            VStack(spacing: 9) {
                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 30, ring: .clear)
                    .overlay(Circle().inset(by: -3.5).strokeBorder(mine ? Palette.on : .clear, lineWidth: 1.5))
                Text(teachName(person))
                    .textRole(.small)
                    .lineLimit(1)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .opacity(mine ? 1 : taken.contains(person.id) ? 0.3 : 0.75)
        }
        .buttonStyle(.pressableIcon)
        .help(teachName(person))
        .accessibilityAddTraits(mine ? .isSelected : [])
    }

    /// Return picks whoever has just this name, also when others have it in theirs, or the only one found.
    /// It adds the typed name when nobody has it.
    private func pickFirst() {
        guard !typed.isEmpty else {
            return
        }
        let found = found
        let named = named
        if let person = found.first(where: { $0.id == named?.id }) ?? (found.count == 1 ? found.first : nil) {
            pick(person.id)
        } else if offerNew {
            addNew()
        }
    }

    /// With nothing typed, the name goes in the search field first.
    private func addNew() {
        guard !typed.isEmpty else {
            focused = true
            return
        }
        if let person = library.person(named: typed) ?? SaveTrouble.telling({ try library.addPerson(named: typed) }) {
            pick(person.id)
        }
    }
}
