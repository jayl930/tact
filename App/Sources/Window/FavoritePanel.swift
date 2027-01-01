import DesignSystem
import SwiftUI
import TactCore

/// Adds a favorite, over whatever page is showing: pick a meeting, people or a folder, name it, Add.
/// More than one pick makes one favorite, of the transcripts that match them all.
struct FavoritePanel: View {
    @Environment(Library.self) private var library
    let close: () -> Void
    @State private var filter = TranscriptFilter()
    @State private var tab = FilterTab.meetings
    /// What was typed as its name; nil until then, and the first pick's name stands in.
    @State private var typed: String?
    @FocusState private var naming: Bool

    private var suggested: String { library.suggestedName(for: filter) ?? "" }
    private var alreadyThere: Bool { library.favorites.contains { $0.filter == filter } }

    var body: some View {
        PagePanel(title: tr("Add to favorites", "즐겨찾기 추가"), width: 380, close: close) { room in
            VStack(spacing: Space.small) {
                Segmented(selection: $tab, options: [.meetings, .people, .folders], fills: true) { $0.title }
                switch tab {
                case .people: PeoplePick(filter: $filter, roomy: true)
                case .folders: FolderPick(filter: $filter, roomy: true)
                default: MeetingPick(filter: $filter, roomy: true)
                }
            }
            .padding(Space.medium)
            // Ends the list about half way through a row, so the cut one says that it scrolls.
            .frame(height: min(332, max(180, room - 104)), alignment: .top)
        } footer: {
            Hairline()
            VStack(alignment: .leading, spacing: 10) {
                picks
                HStack(spacing: Space.small) {
                    Text(tr("Name", "이름")).textRole(.secondary).foregroundStyle(Palette.secondary)
                    TextField(hint: suggested, text: Binding { typed ?? suggested } set: { typed = $0 })
                        .textFieldStyle(.plain)
                        .textRole(.body)
                        .focused($naming)
                        .onSubmit(add)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
                        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(naming ? Palette.outline : .clear, lineWidth: 1.5))
                        .accessibilityLabel(tr("Name", "이름"))
                    ActionButton(tr("Add", "추가"), kind: .primary, size: 30, action: add)
                        .disabled(filter.isEmpty || alreadyThere)
                }
            }
            .padding(Space.medium)
        }
    }

    /// What it will show, each with an × that takes it off again. The line is there from the start, so
    /// the first pick doesn't move the list under the pointer.
    private var picks: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                if let meeting = library.meetings.first(where: { $0.id == filter.meetingID }) {
                    FilterChip(kind: tr("Meeting", "회의"), name: meeting.name) { filter.meetingID = nil }
                }
                ForEach(filter.personIDs.compactMap(library.person)) { person in
                    FilterChip(kind: tr("Person", "사람"), name: person.name) { filter.personIDs.removeAll { $0 == person.id } }
                }
                if let folder = library.folder(filter.folderID) {
                    FilterChip(kind: tr("Folder", "폴더"), name: folder.name) { filter.folderID = nil }
                }
                if alreadyThere {
                    Text(tr("Already in favorites", "이미 즐겨찾기에 있어요")).textRole(.small).foregroundStyle(Palette.secondary)
                }
            }
        }
        .scrollIndicators(.never)
        .frame(height: 22)
    }

    private func add() {
        guard !filter.isEmpty, !alreadyThere else {
            return
        }
        if SaveTrouble.telling({ try library.addFavorite(named: typed ?? "", filter: filter, colors: Palette.favorites.count) }) != nil {
            close()
        }
    }
}
