import DesignSystem
import SwiftUI
import TactCore

/// The voices of a note or an audio file, one row each, most talk first. A few good parts of each are picked
/// already; opening its parts is only for changing them.
struct TeachVoices: View {
    let session: TeachingSession
    /// Names a voice.
    let name: (TeachingSession.Voice, Person.ID) -> Void
    /// The voice whose parts are open under it, and the one whose "who is this" is open.
    @State private var open: Int?
    @State private var picking: Int?
    /// Narrow: the parts button shows only how many, so the name keeps some room.
    @State private var compact = false

    /// - Parameter open: The voice whose parts are open from the start.
    init(session: TeachingSession, open: Int? = nil, name: @escaping (TeachingSession.Voice, Person.ID) -> Void) {
        self.session = session
        self.name = name
        _open = State(initialValue: open)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(session.voices) { voice in
                    VoiceRow(session: session, voice: voice, compact: compact, open: $open, picking: $picking) { person in
                        picking = nil
                        name(voice, person)
                    }
                }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.bottom, Space.large)
            .animation(Motion.expand, value: open)
            .animation(Motion.expand, value: picking)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { compact = $0 }
        // Its parts can't be changed any more: on to the next one, or none.
        .onChange(of: isOpenLearned) { _, learned in
            if learned {
                open = session.nextToLearn(after: open)
            }
        }
    }

    private var isOpenLearned: Bool {
        session.voices.first { $0.id == open }.map(session.isLearned) ?? false
    }
}

/// One voice: who, how well it is known, a listen, its picked parts and Learn. The listen, parts and
/// Learn sit in columns of their own, so they line up from row to row whatever the row says.
private struct VoiceRow: View {
    @Environment(VoiceListener.self) private var listener
    @Environment(Library.self) private var library
    let session: TeachingSession
    let voice: TeachingSession.Voice
    let compact: Bool
    @Binding var open: Int?
    @Binding var picking: Int?
    let name: (Person.ID) -> Void

    private static let actionWidth: CGFloat = 104
    private var partsWidth: CGFloat { compact ? 48 : 124 }

    var body: some View {
        let person = voice.personID.flatMap(library.person)
        let (kept, others) = session.parts(of: voice)
        let learned = session.isLearned(voice)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.small) {
                SpeakerAvatar(person: person, number: voice.number, size: 28)
                    .padding(.trailing, Space.tight)
                VStack(alignment: .leading, spacing: 2) {
                    who(person)
                    Text(state(person))
                        .textRole(.small)
                        .foregroundStyle(stateColor(person))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // ZStacks, not Groups: an empty Group is no view at all, and its column would go with it.
                ZStack { listen(kept.first ?? voice.parts.first) }
                    .frame(width: 26)
                ZStack {
                    if !learned {
                        partsButton(kept)
                    }
                }
                .frame(width: partsWidth, alignment: .trailing)
                action(person: person, learned: learned)
                    .frame(width: Self.actionWidth, alignment: .trailing)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            if picking == voice.id {
                VoicePersonPicker(current: voice.personID, taken: taken, pick: name, cancel: { picking = nil })
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.leading, 40)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
            if open == voice.id {
                parts(kept, others)
                    .padding(.bottom, Space.small)
                    .transition(Motion.reveal)
            }
            Hairline()
        }
        // For what opens and closes. A little wider than the row: the ring of a segment picked by keyboard is
        // drawn around it.
        .padding(.horizontal, Space.tight)
        .clipped()
        .padding(.horizontal, -Space.tight)
    }

    /// The name, and a way to change who it is: a wrong pick can be put right here.
    @ViewBuilder
    private func who(_ person: Person?) -> some View {
        if let person {
            Button {
                picking = picking == voice.id ? nil : voice.id
                open = nil
            } label: {
                HStack(spacing: 4) {
                    Text(teachName(person)).textRole(.body, emphasized: true)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Change speaker", "다른 사람으로 바꾸기"))
        } else {
            Text(voice.label)
                .textRole(.body, emphasized: true)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
    }

    /// "4 parts · 48 s ⌄": opens the parts to change them.
    private func partsButton(_ kept: [VoicePart]) -> some View {
        let count = tr(kept.count == 1 ? "1 part" : "\(kept.count) parts", "\(kept.count)개 구간")
        let seconds = AppLanguage.current.secondsLength(VoiceParts.seconds(kept))
        return Button {
            open = open == voice.id ? nil : voice.id
            picking = nil
        } label: {
            HStack(spacing: 5) {
                Text(compact ? "\(kept.count)" : count + " · " + seconds)
                    .monospacedDigit()
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(open == voice.id ? 180 : 0))
            }
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
        }
        .buttonStyle(ActionStyle(kind: .quiet))
        .help(tr("Select segments · \(count) · \(seconds)", "구간 직접 선택 · \(count) · \(seconds)"))
        .accessibilityLabel(count + " · " + seconds)
    }

    @ViewBuilder
    private func action(person: Person?, learned: Bool) -> some View {
        if person == nil {
            ActionButton(tr("Who is this?", "사람 선택")) {
                picking = picking == voice.id ? nil : voice.id
                open = nil
            }
        } else if learned {
            Label(tr("Learned", "학습 완료"), systemImage: "checkmark")
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        } else {
            ActionButton(learnTitle(person)) { session.add(voice) }
                .disabled(!session.canAdd(voice) || session.adding != nil)
                .transaction { $0.animation = nil }
        }
    }

    /// A voice that is known well needs no more, but may get it.
    private func learnTitle(_ person: Person?) -> String {
        if session.isLearning(voice) {
            return tr("Learning…", "학습 중…")
        }
        let isStrong = person.map { library.voiceStrength(of: $0.id) == .strong } ?? false
        return isStrong ? tr("Teach more", "추가 학습") : tr("Learn", "학습")
    }

    /// The ticked parts first, so what will be learned is in sight; then the others. One that is ticked or
    /// unticked moves to where it belongs, as the same row. Lazy: a long note has hundreds.
    private func parts(_ kept: [VoicePart], _ others: [VoicePart]) -> some View {
        let playing = listener.playing.flatMap { $0.owner == session.id && $0.voice == voice.id ? $0.part : nil }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(PartLine.lines(kept, others)) { line in
                switch line {
                case .part(let part, let isKept):
                    PartRow(session: session, voice: voice, part: part, isKept: isKept, isPlaying: playing == part.id)
                case .heading:
                    Text(tr("Not selected", "선택 안 한 구간"))
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, kept.isEmpty ? Space.tight : Space.medium)
                        .padding(.bottom, Space.tight)
                }
            }
        }
        .animation(Motion.row, value: kept.map(\.id))
    }

    /// Plays the first picked part: enough to hear whose voice it is.
    @ViewBuilder
    private func listen(_ part: VoicePart?) -> some View {
        if let part {
            let playing = listener.playing?.owner == session.id && listener.playing?.voice == voice.id
            ListenButton(size: 26, playing: playing) {
                if playing {
                    listener.stop()
                } else {
                    listener.toggle(part, of: voice, on: session)
                }
            }
        }
    }

    private var taken: Set<UUID> {
        Set(session.voices.filter { $0.id != voice.id }.compactMap(\.personID))
    }

    private func state(_ person: Person?) -> String {
        if let error = session.errors[voice.id] {
            return ErrorText.show(error)
        }
        guard let person else {
            return tr("Unassigned", "미지정")
        }
        let learned = library.clips(of: person.id).count
        let count = AppLanguage.current.pick(AppLanguage.clips(learned), "\(learned)회 학습")
        switch library.voiceStrength(of: person.id) {
        case .none: return tr("New voice", "미등록")
        case .strong: return tr("Strong voice profile · \(count)", "\(count) · 충분")
        default: return tr("Voice known · \(count)", count)
        }
    }

    private func stateColor(_ person: Person?) -> Color {
        if session.errors[voice.id] != nil {
            return Palette.warning
        }
        guard let person else {
            return Palette.secondary
        }
        return library.voiceStrength(of: person.id) == .none ? Palette.warning : Palette.secondary
    }
}

/// One part of a voice, opened under its row: tick it to learn from it, play it to hear it.
private struct PartRow: View {
    @Environment(VoiceListener.self) private var listener
    let session: TeachingSession
    let voice: TeachingSession.Voice
    let part: VoicePart
    /// Told from outside: a row that asked itself would be drawn again with every other one's tick.
    let isKept: Bool
    let isPlaying: Bool

    var body: some View {
        HoverRow(radius: 8, selected: isPlaying) {
            session.toggle(part.id, of: voice.id)
        } content: {
            HStack(alignment: .top, spacing: 12) {
                CheckBox(on: isKept).padding(.top, 2)
                // The play button goes here, on top of the row.
                Color.clear.frame(width: 26, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(PlayerBar.clock(part.range.start) + " · " + AppLanguage.current.secondsLength(part.range.duration))
                    if let problem = part.problem {
                        Text(problem.title(.current)).foregroundStyle(Palette.warning)
                    }
                }
                .textRole(.small)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .fixedSize()
                .frame(minWidth: 96, alignment: .leading)
                Text(part.text ?? "")
                    .textRole(.body)
                    .lineLimit(isPlaying ? nil : 2)
                    .opacity(isKept ? 1 : 0.5)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .help(part.text ?? "")
            }
            .animation(Motion.expand, value: isPlaying)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .accessibilityValue(isKept ? tr("Selected", "선택됨") : tr("Excluded", "제외됨"))
        .overlay(alignment: .topLeading) {
            ListenButton(size: 22, playing: isPlaying, label: tr("Play segment", "구간 재생")) {
                listener.toggle(part, of: voice, on: session)
            }
            .padding(.leading, 40)
            .padding(.top, 7)
        }
    }
}

/// What is listed under a voice: its parts, and the heading over the ones that aren't ticked.
private enum PartLine: Identifiable {
    case part(VoicePart, isKept: Bool)
    case heading

    var id: Int {
        switch self {
        case .part(let part, _): part.id
        case .heading: -1
        }
    }

    static func lines(_ kept: [VoicePart], _ others: [VoicePart]) -> [PartLine] {
        kept.map { .part($0, isKept: true) } + (others.isEmpty ? [] : [.heading]) + others.map { .part($0, isKept: false) }
    }
}

private extension VoiceListener {
    func toggle(_ part: VoicePart, of voice: TeachingSession.Voice, on page: TeachingSession) {
        toggle(Place(owner: page.id, voice: voice.id, part: part.id), in: voice.audioPath,
               from: part.range.start, for: part.range.duration)
    }
}

/// The tick in front of a part.
private struct CheckBox: View {
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        shape
            .fill(on ? Palette.buttonBackground : .clear)
            .overlay { shape.strokeBorder(on ? .clear : Palette.off, lineWidth: 1.5) }
            .overlay {
                if on {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.buttonForeground)
                }
            }
            .frame(width: 16, height: 16)
    }
}
