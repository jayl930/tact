import DesignSystem
import SwiftUI
import TactCore

/// Recurring meetings. Their order here is the order in the popover.
struct MeetingsPage: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @State private var selection: UUID?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Meetings").font(.system(size: 20, weight: .semibold))
                    Spacer()
                    PlainButton("New meeting") { addMeeting() }
                }
                .padding(16)
                Text("Drag to reorder. This is the order in the popover.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 16)
                List(selection: $selection) {
                    ForEach(library.meetings) { meeting in
                        HStack(spacing: 10) {
                            Circle().fill(Palette.person(meeting.colorIndex)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(meeting.name).font(.system(size: 13, weight: .medium))
                                Text(subtitle(meeting)).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                            }
                            Spacer()
                            PeopleAvatars(ids: Array(meeting.attendeeIDs.prefix(3)), size: 18)
                        }
                        .padding(.vertical, 4)
                        .tag(meeting.id)
                    }
                    .onMove { from, to in
                        var ids = library.meetings.map(\.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        try? library.reorderMeetings(ids)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .frame(width: 330)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            if let meeting = library.meetings.first(where: { $0.id == (selection ?? library.meetings.first?.id) }) {
                MeetingEditor(meeting: meeting)
                    .id(meeting.id)
            } else {
                Text("Save a meeting you have often, with its people and defaults.")
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func subtitle(_ meeting: Meeting) -> String {
        let language = settings.languages.contains(meeting.language) ? meeting.language : settings.languages.first ?? meeting.language
        return [meeting.mode.title, Languages.name(language), library.folder(meeting.folderID)?.name ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func addMeeting() {
        let meeting = Meeting(
            name: "New meeting",
            colorIndex: library.meetings.count,
            mode: .inPerson,
            language: settings.languages.first ?? "en",
            folderID: library.folders.first?.id,
            attendeeIDs: library.people.filter(\.isMe).map(\.id),
            position: library.meetings.count
        )
        try? library.save(meeting)
        selection = meeting.id
    }
}

struct MeetingEditor: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @State var meeting: Meeting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack {
                    Circle().fill(Palette.person(meeting.colorIndex)).frame(width: 10, height: 10)
                    TextField("Name", text: $meeting.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18, weight: .semibold))
                        .onSubmit(save)
                    Spacer()
                    Text("\(library.recordings.filter { $0.meetingID == meeting.id }.count) transcripts")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                    PlainButton("Delete") { try? library.delete(meeting) }
                }

                section("People") {
                    FlowLayout(spacing: 6) {
                        ForEach(meeting.attendeeIDs.compactMap(library.person)) { person in
                            HStack(spacing: 6) {
                                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 18, ring: .clear)
                                Text(person.name).font(.system(size: 12))
                                Button {
                                    meeting.attendeeIDs.removeAll { $0 == person.id }
                                    save()
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Palette.secondary)
                                .accessibilityLabel("Remove \(person.name)")
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 9)
                            .frame(height: 26)
                            .background(Palette.tile, in: Capsule())
                        }
                        Menu("Add person or group") {
                            ForEach(library.groups) { group in
                                Button(group.name) { add(group.memberIDs) }
                            }
                            if !library.groups.isEmpty {
                                Divider()
                            }
                            ForEach(library.people.filter { !meeting.attendeeIDs.contains($0.id) }) { person in
                                Button(person.name) { add([person.id]) }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .font(.system(size: 12))
                    }
                }

                section("Defaults", note: "Picking this meeting in the popover sets these. You can still change them for one recording.") {
                    // One row when there's room, stacked in a narrow window.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { defaults }
                        VStack(alignment: .leading, spacing: 8) { defaults }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: meeting) { save() }
                }

                section("File name") {
                    let file = FileNaming.fileName(title: meeting.name, date: Date())
                    Text("Saves as \(library.folder(meeting.folderID).map { "\($0.name)/" } ?? "")\(file)")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(24)
        }
        .onDisappear(perform: save)
    }

    @ViewBuilder
    private var defaults: some View {
        Picker("Mode", selection: $meeting.mode) {
            ForEach(MeetingMode.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .fixedSize()
        // A removed language or folder shows the one the popover will use instead, not a blank.
        Picker("Language", selection: Binding(
            get: { settings.languages.contains(meeting.language) ? meeting.language : settings.languages.first ?? meeting.language },
            set: { meeting.language = $0 }
        )) {
            ForEach(settings.languages, id: \.self) { Text(Languages.name($0)).tag($0) }
        }
        .fixedSize()
        Picker("Save to", selection: Binding(get: { library.folder(meeting.folderID)?.id }, set: { meeting.folderID = $0 })) {
            ForEach(library.folders) { Text($0.name).tag(Optional($0.id)) }
        }
        .fixedSize()
    }

    private func add(_ ids: [UUID]) {
        for id in ids where !meeting.attendeeIDs.contains(id) {
            meeting.attendeeIDs.append(id)
        }
        save()
    }

    private func save() {
        try? library.update(meeting)
    }

    private func section(_ title: String, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
            content()
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
        }
    }
}
