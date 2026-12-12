import AppKit
import AVFoundation
import DesignSystem
import SwiftUI
import TactCore

struct PeoplePage: View {
    enum Tab: CaseIterable {
        case people, groups

        @MainActor var title: String {
            switch self {
            case .people: Page.people.title
            case .groups: tr("Groups", "그룹")
            }
        }
    }

    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    @State private var tab: Tab = .people
    @State private var selection: UUID?
    @State private var teaching = false

    var body: some View {
        if teaching {
            TeachVoicesView(done: {
                teacher.reset()
                teaching = false
            })
        } else {
            list
        }
    }

    private var list: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tr("People", "사람")).font(.system(size: 20, weight: .semibold))
                    Spacer()
                    Picker("", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { tab in
                            Text("\(tab.title) \(tab == .people ? library.people.count : library.groups.count)").tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if tab == .groups && library.groups.isEmpty {
                    VStack(spacing: 8) {
                        Text(tr("No groups yet", "아직 그룹이 없습니다")).font(.system(size: 13, weight: .semibold))
                        Text(tr("A group adds a whole team to a meeting in one click.", "그룹을 만들면 팀 전체를 한 번에 회의에 추가할 수 있습니다."))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                        Button { add() } label: {
                            Text(tr("New group", "새 그룹"))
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
                    PlainButton(tab == .people ? tr("Add person", "사람 추가") : tr("New group", "새 그룹")) { add() }
                    Spacer()
                    PlainButton(tr("Teach voices…", "목소리 학습…")) { teaching = true }
                }
            }
            .padding(16)
            .frame(width: 330)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            Group {
                if tab == .people, let person = library.people.first(where: { $0.id == selection }) ?? library.people.first {
                    PersonDetail(person: person, teach: { teaching = true }).id(person.id)
                } else if tab == .groups, let group = library.groups.first(where: { $0.id == selection }) ?? library.groups.first {
                    GroupDetail(group: group).id(group.id)
                } else {
                    Text(tr("Nothing selected", "선택한 항목이 없습니다")).foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func personRow(_ person: Person) -> some View {
        let strength = library.voiceStrength(of: person.id).title(.current)
        return HStack(spacing: 10) {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 28, ring: .clear)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(.system(size: 13, weight: .medium))
                if let strength {
                    Text(tr("Voice · \(strength)", "목소리 · \(strength)")).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
            }
            Spacer()
        }
        .padding(8)
        .background(selection == person.id ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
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
                Text(AppLanguage.people(group.memberIDs.count)).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(selection == group.id ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture {
            selection = group.id
            teaching = false
        }
    }

    private func add() {
        teaching = false
        if tab == .people {
            let person = Person(name: tr("New person", "새 사람"), colorIndex: library.people.count)
            try? library.save(person)
            selection = person.id
        } else {
            let group = PersonGroup(name: tr("New group", "새 그룹"))
            try? library.save(group)
            selection = group.id
        }
    }
}

struct PersonDetail: View {
    @Environment(Library.self) private var library
    @State var person: Person
    let teach: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 44, ring: .clear)
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(tr("Name", "이름"), text: $person.name)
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
                        PlainButton(tr("Delete", "삭제")) {
                            // The database drops their clips; the audio files go too.
                            for clip in clips {
                                try? FileManager.default.removeItem(atPath: clip.audioPath)
                            }
                            try? library.delete(person)
                        }
                    }
                }

                VoiceSection(person: person, teach: teach)
            }
            .padding(24)
        }
        .onDisappear { try? library.update(person) }
    }

    private var clips: [VoiceClip] { library.clips(of: person.id) }
}

/// How well Tact knows a voice, and the samples it learned from. Removing one rebuilds the voice.
struct VoiceSection: View {
    @Environment(Library.self) private var library
    let person: Person
    let teach: () -> Void
    @State private var removed: [VoiceClip] = []
    @State private var player: AVAudioPlayer?
    @State private var playing: UUID?

    var body: some View {
        let clips = library.clips(of: person.id)
        let seconds = clips.reduce(0) { $0 + $1.duration }
        let strength = VoiceStrength(seconds: seconds)
        let meetings = Set(clips.map { $0.recordingID?.uuidString ?? $0.source }).count
        let rows = (clips + removed).sorted { $0.createdAt > $1.createdAt }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Voice", "목소리")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
                Spacer()
                PlainButton(tr("Teach more…", "더 학습…"), action: teach)
            }
            if let title = strength.title(.current) {
                let length = AppLanguage.current.secondsLength(seconds)
                HStack(spacing: 12) {
                    HStack(spacing: 3) {
                        ForEach(0..<4) { bar in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(bar < Self.bars(seconds) ? Palette.on : Palette.control)
                                .frame(width: 14, height: 6)
                        }
                    }
                    Text("\(title) · " + tr("\(length) from \(meetings) \(meetings == 1 ? "meeting" : "meetings")", "회의 \(meetings)개에서 \(length)"))
                        .font(.system(size: 13, weight: .medium))
                }
            }
            Text(strength == .strong
                 ? tr("More samples won't change much now, so you can stop here.", "이제 더 추가해도 크게 달라지지 않습니다.")
                 : tr("About 2 minutes of clear speech from a few meetings is enough.", "여러 회의에서 또렷한 말소리를 2분 정도 모으면 충분합니다."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
            VStack(spacing: 0) {
                ForEach(rows) { clip in
                    sampleRow(clip, removed: removed.contains { $0.id == clip.id })
                }
            }
            Text(tr("Tact only adds samples you choose. If one sounds wrong, remove it and the voice is rebuilt without it.", "직접 고른 샘플만 추가합니다. 잘못된 샘플은 제거하면 나머지로 목소리를 다시 만듭니다."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
        }
        .onDisappear {
            player?.stop()
            for clip in removed {
                try? FileManager.default.removeItem(atPath: clip.audioPath)
            }
        }
    }

    /// 1 bar from the first sample, 2 from 30 s, 3 from 90 s, 4 from 150 s.
    static func bars(_ seconds: Double) -> Int {
        switch seconds {
        case 150...: 4
        case 90...: 3
        case 30...: 2
        case 1...: 1
        default: 0
        }
    }

    private func sampleRow(_ clip: VoiceClip, removed isRemoved: Bool) -> some View {
        HStack(spacing: 12) {
            Button { play(clip) } label: {
                Image(systemName: playing == clip.id ? "stop.fill" : "play.fill").font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .disabled(isRemoved)
            .accessibilityLabel(playing == clip.id ? tr("Stop", "중지") : tr("Play sample", "샘플 재생"))
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.source).font(.system(size: 12)).lineLimit(1)
                Text([
                    AppLanguage.current.day(clip.createdAt),
                    tr(clip.parts == 1 ? "1 part" : "\(clip.parts) parts", "\(clip.parts)개 구간"),
                    AppLanguage.current.secondsLength(clip.duration),
                ].joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            .opacity(isRemoved ? 0.4 : 1)
            Spacer()
            Button(isRemoved ? tr("Undo", "되돌리기") : tr("Remove", "제거")) {
                if isRemoved {
                    removed.removeAll { $0.id == clip.id }
                    try? library.save(clip)
                } else {
                    if playing == clip.id {
                        player?.stop()
                        playing = nil
                    }
                    try? library.delete(clip)
                    removed.append(clip)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondary)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func play(_ clip: VoiceClip) {
        player?.stop()
        if playing == clip.id {
            playing = nil
            return
        }
        player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: clip.audioPath))
        player?.play()
        playing = player == nil ? nil : clip.id
    }
}

struct GroupDetail: View {
    @Environment(Library.self) private var library
    @State var group: PersonGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                TextField(tr("Name", "이름"), text: $group.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .semibold))
                    .onSubmit { try? library.update(group) }
                Spacer()
                PlainButton(tr("Delete", "삭제")) { try? library.delete(group) }
            }
            Text(tr("Members", "구성원")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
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
