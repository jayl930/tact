import DesignSystem
import SwiftUI
import TactCore

/// Who a voice in Teach voices is: the popover's grid of people with a search, opened under the voice.
/// Typing a name nobody has yet offers to add them.
struct VoicePersonPicker: View {
    @Environment(Library.self) private var library
    /// Who the voice is now, ringed.
    let current: UUID?
    /// People already given to another voice here: dimmed, still possible.
    let taken: Set<UUID>
    let pick: (UUID) -> Void
    let cancel: () -> Void
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                TextField(hint: tr("Who is this?", "누구인가요?"), text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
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
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondary)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
                        Text(library.people.isEmpty ? tr("No people yet", "아직 사람이 없어요") : tr("No one by that name yet", "아직 없는 이름이에요"))
                            .font(.system(size: 11))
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
                HeaderButton(tr("Cancel", "취소"), style: .quiet, action: cancel)
                Spacer(minLength: 0)
                Button(action: addNew) {
                    Text(typed.isEmpty ? tr("New person", "새 사람") : tr("Add “\(typed)”", "“\(typed)” 추가"))
                        .font(.system(size: 12, weight: .semibold))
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
        }
        .padding(12)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
    }

    private var typed: String { search.trimmingCharacters(in: .whitespaces) }

    private var found: [Person] {
        library.peopleByRecentMeeting.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }
    }

    /// A typed name that matches nobody is the obvious next step.
    private var offerNew: Bool { !typed.isEmpty && found.isEmpty }

    private func cell(_ person: Person) -> some View {
        let mine = person.id == current
        return Button { pick(person.id) } label: {
            VStack(spacing: 9) {
                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 30, ring: .clear)
                    .overlay(Circle().inset(by: -3.5).strokeBorder(mine ? Palette.on : .clear, lineWidth: 1.5))
                Text(person.name)
                    .font(.system(size: 11))
                    .lineLimit(1)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .opacity(mine ? 1 : taken.contains(person.id) ? 0.3 : 0.75)
        }
        .buttonStyle(.pressableIcon)
        .help(person.name)
        .accessibilityAddTraits(mine ? .isSelected : [])
    }

    /// Return picks the only one found, or adds the typed name when nobody has it.
    private func pickFirst() {
        if found.count == 1, let person = found.first, !typed.isEmpty {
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
        if let person = library.person(named: typed) ?? (try? library.addPerson(named: typed)) {
            pick(person.id)
        }
    }
}
