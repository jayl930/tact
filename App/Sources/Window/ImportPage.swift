import AppKit
import AVFoundation
import DesignSystem
import SwiftUI
import TactCore
import UniformTypeIdentifiers

/// Transcribe audio recorded elsewhere. Files on the left; which meeting it was on the right,
/// with the same click-to-cycle tiles as the popover.
struct ImportPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(Navigation.self) private var navigation
    @State private var files: [ImportFile] = []
    @State private var meetingID: UUID?
    @State private var newName = ""
    @State private var mode: MeetingMode = .inPerson
    @State private var language = ""
    @State private var folderID: UUID?
    @State private var attendeeIDs: [UUID] = []
    @State private var choosingPeople = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import").font(.system(size: 20, weight: .semibold)).kerning(-0.3)
                Text("Transcribe audio you recorded somewhere else.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 18, leading: 28, bottom: 16, trailing: 28))
            Rectangle().fill(Palette.hairline).frame(height: 1)

            HStack(spacing: 0) {
                filesColumn
                    .padding(EdgeInsets(top: 20, leading: 28, bottom: 20, trailing: 24))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Palette.hairline).frame(width: 1)
                meetingColumn
                    .padding(EdgeInsets(top: 20, leading: 24, bottom: 20, trailing: 24))
                    .frame(width: 300)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .onAppear(perform: applyMeetingDefaults)
        .onChange(of: meetingID) { applyMeetingDefaults() }
    }

    // MARK: Files

    private var filesColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Files")
            Button(action: chooseFiles) {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 14))
                        .frame(width: 36, height: 36)
                        .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Drop audio here, or choose files")
                            .font(.system(size: 13, weight: .medium))
                        Text("m4a, mp3, wav, or video. Several at once is fine.")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .frame(height: 76)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
                .brightness(dropTargeted ? 0.06 : 0)
                .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .dropDestination(for: URL.self) { urls, _ in
                add(urls)
                return true
            } isTargeted: { dropTargeted = $0 }

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(files) { file in
                        FileRow(file: file) { files.removeAll { $0.id == file.id } }
                    }
                    if files.isEmpty {
                        Text("No files yet.")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: Meeting

    private var meetingColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                heading("Meeting")
                ForEach(library.meetings) { meeting in
                    MeetingChoice(name: meeting.name, selected: meetingID == meeting.id) {
                        Palette.person(meeting.colorIndex)
                    } action: { meetingID = meeting.id }
                }
                MeetingChoice(name: "New meeting", selected: meetingID == nil) {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 1.5]))
                } action: { meetingID = nil }
                if meetingID == nil {
                    TextField("Name this meeting", text: $newName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.off.opacity(0.6)))
                        .padding(.top, 2)
                }
            }

            tiles

            Button { choosingPeople.toggle() } label: {
                HStack(spacing: 8) {
                    if attendeeIDs.isEmpty {
                        Image(systemName: "plus")
                            .font(.system(size: 8, weight: .semibold))
                            .frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                    } else {
                        PeopleAvatars(ids: attendeeIDs)
                    }
                    Text(peopleLabel)
                    Spacer()
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -6)
            .popover(isPresented: $choosingPeople, arrowEdge: .bottom) {
                PeopleChooser(ids: $attendeeIDs)
            }

            Spacer(minLength: 0)

            Button(action: importFiles) {
                let count = files.filter(\.readable).count
                Text(count > 1 ? "Import \(count) files" : "Import")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .foregroundStyle(Palette.buttonForeground)
                    .background(Palette.buttonBackground, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canImport)
            .opacity(canImport ? 1 : 0.4)
        }
    }

    private var tiles: some View {
        let modes = MeetingMode.allCases
        let languages = settings.languages.isEmpty ? ["en"] : settings.languages
        let folders = library.folders
        return HStack(spacing: 6) {
            TileFace(label: "Mode", value: mode.title,
                     position: modes.firstIndex(of: mode) ?? 0, count: modes.count) {
                withAnimation(.smooth(duration: 0.35)) { mode = Self.next(modes, after: mode) }
            }
            TileFace(label: "Language", value: Languages.name(language),
                     position: languages.firstIndex(of: language) ?? 0, count: languages.count) {
                guard languages.count > 1 else {
                    return
                }
                withAnimation(.smooth(duration: 0.35)) { language = Self.next(languages, after: language) }
            }
            if let folder = library.folder(folderID) {
                TileFace(label: "Save to", value: folder.name,
                         position: folders.firstIndex { $0.id == folder.id } ?? 0, count: folders.count) {
                    guard folders.count > 1 else {
                        return
                    }
                    withAnimation(.smooth(duration: 0.35)) { folderID = Self.next(folders.map(\.id), after: folder.id) }
                }
            } else {
                TileFace(label: "Save to", value: "Add folder", position: 0, count: 0) { navigation.page = .folders }
            }
        }
    }

    private var peopleLabel: String {
        switch attendeeIDs.count {
        case 0: "Add people"
        case 1: "1 person"
        default: "\(attendeeIDs.count) people"
        }
    }

    private var canImport: Bool {
        files.contains(where: \.readable) && library.folder(folderID) != nil
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.secondary)
            .padding(.bottom, 2)
    }

    private static func next<T: Equatable>(_ list: [T], after value: T) -> T {
        guard let i = list.firstIndex(of: value) else {
            return list.first ?? value
        }
        return list[(i + 1) % list.count]
    }

    // MARK: Actions

    private func applyMeetingDefaults() {
        let meeting = library.meetings.first { $0.id == meetingID }
        let languages = settings.languages.isEmpty ? ["en"] : settings.languages
        mode = meeting?.mode ?? .inPerson
        language = meeting.map(\.language).flatMap { languages.contains($0) ? $0 : nil } ?? languages[0]
        folderID = meeting?.folderID.flatMap { library.folder($0)?.id } ?? library.folder(folderID)?.id ?? library.folders.first?.id
        attendeeIDs = meeting?.attendeeIDs ?? []
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else {
            return
        }
        add(panel.urls)
    }

    private func add(_ urls: [URL]) {
        for url in urls where ImportFile.isMedia(url) && !files.contains(where: { $0.url == url }) {
            files.append(ImportFile(url: url))
        }
    }

    private func importFiles() {
        let meeting = library.meetings.first { $0.id == meetingID }
        let name = newName.trimmingCharacters(in: .whitespaces)
        for file in files where file.readable {
            let draft = LaunchDraft(
                meetingID: meeting?.id,
                title: meeting?.name ?? (name.isEmpty ? file.url.deletingPathExtension().lastPathComponent : name),
                mode: mode,
                language: language,
                folderID: folderID,
                attendeeIDs: attendeeIDs
            )
            app.importAudio(file.url, draft: draft)
        }
        files = []
        newName = ""
        navigation.page = .transcripts
    }
}

/// A picked file with what we can tell about it up front.
struct ImportFile: Identifiable, Equatable {
    let url: URL
    let meta: String
    /// Has audio Tact can decode. Files without it are listed with a note and skipped.
    let readable: Bool
    var id: URL { url }

    init(url: URL) {
        self.url = url
        var parts: [String] = []
        let file = try? AVAudioFile(forReading: url)
        readable = (file?.length ?? 0) > 0 && (file?.processingFormat.sampleRate ?? 0) > 0
        if !readable {
            meta = "Tact can't read audio from this file. It will be skipped."
            return
        }
        if let file {
            let seconds = Int(Double(file.length) / file.processingFormat.sampleRate)
            parts.append(seconds >= 3600
                ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                : String(format: "%d:%02d", seconds / 60, seconds % 60))
        }
        if let date = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate {
            parts.append(date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
        }
        meta = parts.joined(separator: " · ")
    }

    static func isMedia(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else {
            return false
        }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }
}

private struct FileRow: View {
    let file: ImportFile
    let remove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.url.lastPathComponent)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !file.meta.isEmpty {
                        Text(file.meta)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(Palette.secondary)
                    }
                }
                Spacer()
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondary)
                .accessibilityLabel("Remove \(file.url.lastPathComponent)")
            }
            .frame(height: 48)
            Rectangle().fill(Palette.hairline).frame(height: 1)
        }
    }
}

/// One row in the meeting list: a small color square and the name; the chosen one gets the tile background.
private struct MeetingChoice<Swatch: View>: View {
    let name: String
    let selected: Bool
    @ViewBuilder let swatch: () -> Swatch
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                swatch()
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .frame(width: 10, height: 10)
                    .padding(.horizontal, 2)
                Text(name)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(selected ? Palette.tile : (hovering ? Palette.tile.opacity(0.5) : .clear),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Groups and people to toggle for an import, in a small popover.
private struct PeopleChooser: View {
    @Environment(Library.self) private var library
    @Binding var ids: [UUID]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !library.groups.isEmpty {
                FlowRow(library.groups) { group in
                    let all = group.memberIDs.allSatisfy(ids.contains)
                    Button(group.name) { set(group.memberIDs, on: !all) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .foregroundStyle(all ? Palette.background : Palette.text)
                        .background(all ? Palette.on : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(all ? Palette.on : Palette.off))
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 8) {
                ForEach(library.people) { person in
                    let on = ids.contains(person.id)
                    Button { set([person.id], on: !on) } label: {
                        VStack(spacing: 4) {
                            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 30, ring: Palette.background)
                                .overlay(Circle().inset(by: -4).strokeBorder(on ? Palette.on : .clear, lineWidth: 2))
                            Text(person.name).font(.system(size: 11)).lineLimit(1)
                        }
                        .opacity(on ? 1 : 0.55)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(14)
        .frame(width: 280)
        .foregroundStyle(Palette.text)
    }

    private func set(_ members: [UUID], on: Bool) {
        var set = Set(ids)
        if on {
            set.formUnion(members)
        } else {
            set.subtract(members)
        }
        ids = library.people.map(\.id).filter(set.contains)
    }
}
