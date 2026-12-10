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
        [meeting.mode.title, Languages.name(meeting.language), library.folder(meeting.folderID)?.name ?? ""]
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
                    HStack(spacing: 8) {
                        Picker("Mode", selection: $meeting.mode) {
                            ForEach(MeetingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker("Language", selection: $meeting.language) {
                            ForEach(settings.languages, id: \.self) { Text(Languages.name($0)).tag($0) }
                        }
                        Picker("Save to", selection: $meeting.folderID) {
                            ForEach(library.folders) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    .onChange(of: meeting) { save() }
                }

                section("File name") {
                    Text("Saves as \(library.folder(meeting.folderID)?.name ?? "")/\(FileNaming.fileName(title: meeting.name, date: Date()))")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(24)
        }
        .onDisappear(perform: save)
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
