import AppKit
import AVFoundation
import DesignSystem
import SwiftUI
import TactCore

struct PeoplePage: View {
    enum Tab: String, CaseIterable {
        case people = "People"
        case groups = "Groups"
    }

    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    @State private var tab: Tab = .people
    @State private var selection: UUID?
    @State private var teaching = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("People").font(.system(size: 20, weight: .semibold))
                    Spacer()
                    Picker("", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { tab in
                            Text("\(tab.rawValue) \(tab == .people ? library.people.count : library.groups.count)").tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if tab == .groups && library.groups.isEmpty {
                    VStack(spacing: 8) {
                        Text("No groups yet").font(.system(size: 13, weight: .semibold))
                        Text("A group adds a whole team to a meeting in one click.")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                        Button { add() } label: {
                            Text("New group")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 14)
                                .frame(height: 28)
                                .foregroundStyle(Palette.buttonForeground)
                                .background(Palette.buttonBackground, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 60)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            if tab == .people {
                                ForEach(library.people) { person in
                                    personRow(person)
                                }
                            } else {
                                ForEach(library.groups) { group in
                                    groupRow(group)
                                }
                            }
                        }
                    }
                }
                HStack {
                    PlainButton(tab == .people ? "Add person" : "New group") { add() }
                    Spacer()
                    PlainButton("Teach voices…") { teaching = true }
                }
            }
            .padding(16)
            .frame(width: 330)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            Group {
                if teaching {
                    TeachVoicesView(done: { teaching = false })
                } else if tab == .people, let person = library.people.first(where: { $0.id == selection }) ?? library.people.first {
                    PersonDetail(person: person).id(person.id)
                } else if tab == .groups, let group = library.groups.first(where: { $0.id == selection }) ?? library.groups.first {
                    GroupDetail(group: group).id(group.id)
                } else {
                    Text("Nothing selected").foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func personRow(_ person: Person) -> some View {
        let clips = library.clips(of: person.id).count
        let status = clips == 0 ? "No voice yet" : (clips < 2 ? "Learning · 1 clip" : "Voice learned · \(clips) clips")
        return HStack(spacing: 10) {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 28, ring: .clear)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(.system(size: 13, weight: .medium))
                Text(status).font(.system(size: 11)).foregroundStyle(clips == 0 ? Palette.warning : Palette.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(selection == person.id && !teaching ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture {
            selection = person.id
            teaching = false
        }
    }

    private func groupRow(_ group: PersonGroup) -> some View {
        HStack(spacing: 10) {
            PeopleAvatars(ids: Array(group.memberIDs.prefix(4)), size: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name).font(.system(size: 13, weight: .medium))
                Text("\(group.memberIDs.count) people").font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(selection == group.id && !teaching ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture {
            selection = group.id
            teaching = false
        }
    }

    private func add() {
        teaching = false
        if tab == .people {
            let person = Person(name: "New person", colorIndex: library.people.count)
            try? library.save(person)
            selection = person.id
        } else {
            let group = PersonGroup(name: "New group")
            try? library.save(group)
            selection = group.id
        }
    }
}

struct PersonDetail: View {
    @Environment(Library.self) private var library
    @State var person: Person
    @State private var player: AVAudioPlayer?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 44, ring: .clear)
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Name", text: $person.name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 18, weight: .semibold))
                            .onSubmit { try? library.update(person) }
                        let groups = library.groups.filter { $0.memberIDs.contains(person.id) }.map(\.name)
                        // Without groups the name sits centred beside the avatar.
                        if !groups.isEmpty {
                            Text(groups.joined(separator: ", "))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.secondary)
                        }
                    }
                    Spacer()
                    if !person.isMe {
                        PlainButton("Delete") {
                            // The database drops their clips; the audio files go too.
                            for clip in clips {
                                try? FileManager.default.removeItem(atPath: clip.audioPath)
                            }
                            try? library.delete(person)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Voice").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
                        Spacer()
                        Text(clips.isEmpty ? "Not learned yet" : "\(clips.count) clips")
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    ForEach(clips) { clip in
                        HStack(spacing: 12) {
                            Button { play(clip) } label: {
                                Image(systemName: "play.fill").font(.system(size: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Play clip")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.source).font(.system(size: 12))
                                Text(String(format: "0:%02d", Int(clip.duration))).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                            }
                            Spacer()
                            Button {
                                try? FileManager.default.removeItem(atPath: clip.audioPath)
                                try? library.delete(clip)
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Palette.secondary)
                            .accessibilityLabel("Remove clip")
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                    }
                    Text("Clips stay on this Mac. More clips from different meetings make matching better.")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(24)
        }
        .onDisappear { try? library.update(person) }
    }

    private var clips: [VoiceClip] { library.clips(of: person.id) }

    private func play(_ clip: VoiceClip) {
        player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: clip.audioPath))
        player?.play()
    }
}

struct GroupDetail: View {
    @Environment(Library.self) private var library
    @State var group: PersonGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                TextField("Name", text: $group.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .semibold))
                    .onSubmit { try? library.update(group) }
                Spacer()
                PlainButton("Delete") { try? library.delete(group) }
            }
            Text("Members").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                ForEach(library.people) { person in
                    let on = group.memberIDs.contains(person.id)
                    Button {
                        if on {
                            group.memberIDs.removeAll { $0 == person.id }
                        } else {
                            group.memberIDs.append(person.id)
                        }
                        try? library.update(group)
                    } label: {
                        VStack(spacing: 4) {
                            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 32, ring: .clear)
                            Text(person.name).font(.system(size: 11)).lineLimit(1)
                        }
                        .opacity(on ? 1 : 0.4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer()
        }
        .padding(24)
        .onDisappear { try? library.update(group) }
    }
}

/// Upload a recording, Tact splits it by voice, you say who is who.
struct TeachVoicesView: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    let done: () -> Void

    private static let colors: [Color] = [0x7A93C2, 0xD08A5C, 0x6FAE8A, 0xA08CC8, 0xB9B27A]
        .map { Color(nsColor: NSColor(srgbRed: CGFloat(($0 >> 16) & 0xFF) / 255, green: CGFloat(($0 >> 8) & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Teach voices").font(.system(size: 18, weight: .semibold))
                Spacer()
                PlainButton("Close") {
                    teacher.reset()
                    done()
                }
            }
            switch teacher.phase {
            case .idle:
                Text("Pick a meeting recording. Tact splits it by voice, then you say who is who.")
                    .foregroundStyle(Palette.secondary)
                PlainButton("Choose audio file…") { choose() }
            case .analyzing(let fraction):
                Text("Finding voices in \(teacher.sourceName)…").foregroundStyle(Palette.secondary)
                ProgressView(value: fraction).tint(Palette.on)
            case .failed(let message):
                Text(message).foregroundStyle(Palette.warning)
                PlainButton("Choose another file…") { choose() }
            case .ready:
                ready
            }
            Spacer()
        }
        .padding(24)
    }

    private var ready: some View {
        @Bindable var teacher = teacher
        return VStack(alignment: .leading, spacing: 16) {
            timeline
            ForEach(Array(teacher.speakers.enumerated()), id: \.element.index) { position, speaker in
                HStack(spacing: 12) {
                    Button { teacher.togglePlay(speaker) } label: {
                        Image(systemName: teacher.playing == speaker.index ? "stop.fill" : "play.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(color(position), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Play a few seconds of Speaker \(letter(position))")
                    .accessibilityLabel(teacher.playing == speaker.index ? "Stop" : "Play Speaker \(letter(position))")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Speaker \(letter(position))").font(.system(size: 13, weight: .medium))
                        Text("\(Int(speaker.talkTime / 60)) min · \(speaker.turns.count) parts")
                            .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    }
                    .frame(width: 130, alignment: .leading)
                    HStack(spacing: 6) {
                        ForEach(library.people) { person in
                            let chosen = teacher.assignments[speaker.index]
                            Button {
                                teacher.assignments[speaker.index] = chosen == person.id ? nil : person.id
                            } label: {
                                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 26, ring: .clear)
                                    .overlay(Circle().inset(by: -3).strokeBorder(chosen == person.id ? Palette.on : .clear, lineWidth: 2))
                                    .opacity(chosen == nil || chosen == person.id ? 1 : 0.35)
                            }
                            .buttonStyle(.plain)
                            .help(person.name)
                        }
                    }
                }
            }
            HStack {
                Text("Speakers you skip aren't saved.").font(.system(size: 11)).foregroundStyle(Palette.secondary)
                Spacer()
                let count = teacher.assignments.count
                Button(count == 0 ? "Save" : "Save \(count) \(count == 1 ? "voice" : "voices")") {
                    try? teacher.save()
                    done()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .foregroundStyle(Palette.buttonForeground)
                .background(Palette.buttonBackground, in: Capsule())
                .disabled(count == 0)
            }
        }
    }

    /// Who spoke when, across the whole file.
    private var timeline: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Palette.tile)
                ForEach(Array(teacher.speakers.enumerated()), id: \.element.index) { position, speaker in
                    ForEach(Array(speaker.turns.enumerated()), id: \.offset) { _, turn in
                        let total = max(teacher.duration, 1)
                        Rectangle()
                            .fill(color(position).opacity(teacher.assignments[speaker.index] == nil ? 0.55 : 1))
                            .frame(width: max(1, geometry.size.width * turn.duration / total))
                            .offset(x: geometry.size.width * turn.start / total)
                    }
                }
            }
        }
        .frame(height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func color(_ position: Int) -> Color { Self.colors[position % Self.colors.count] }

    private func letter(_ position: Int) -> String {
        position < 26 ? String(UnicodeScalar(UInt8(65 + position))) : "\(position + 1)"
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .quickTimeMovie]
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        teacher.analyze(url)
    }
}
