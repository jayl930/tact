import DesignSystem
import SwiftUI
import TactCore

/// A transcript with the menu open that says who a speaker is.
struct IntroVoices: View {
    var body: some View {
        IntroPage(title: tr("Tag each voice once", "목소리는 한 번만 등록하세요"),
                  note: tr("Tact separates speakers automatically—just label who's who the first time.",
                           "누가 말했는지는 Tact가 알아서 구분해요. 처음 한 번만 누구인지 지정해 주세요.")) {
            IntroStage { IntroVoicesPicture(place: VoicesPlace(stage: $0)) }
                .frame(minHeight: VoicesPlace.lowest, maxHeight: .infinity)
                .padding(.bottom, Space.standard)
            // Side by side where both fit on a line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: IntroMetrics.beside) {
                    several
                    Spacer(minLength: 0)
                    voicePrint
                }
                VStack(alignment: .leading, spacing: 0) {
                    several
                    voicePrint
                }
            }
        }
    }

    private var several: some View {
        IntroNote(icon: "person.2", text: tr("To tag several people at once, use Teach voices at the top of a note.",
                                             "여러 명을 한 번에 등록하려면 기록 위쪽의 목소리 학습을 이용해 보세요."))
    }

    private var voicePrint: some View {
        IntroNote(icon: "waveform", text: tr("Tact stores a voice print, not an audio recording.",
                                             "실제 녹음이 아니라 목소리 특징만 저장해요."))
    }
}

/// A line under a picture, for what it doesn't show.
private struct IntroNote: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 11)).frame(width: 16).accessibilityHidden(true)
            Text(text).lineLimit(1)
        }
        .textRole(.secondary)
        .foregroundStyle(Palette.secondary)
        .frame(height: 24)
    }
}

/// Where the transcript's page and its labels are on a stage.
@MainActor
private struct VoicesPlace {
    /// The least height with room for every label at the smallest scale.
    static let lowest: CGFloat = 236
    static let width: CGFloat = 340
    /// The page's top edge.
    static let top: CGFloat = 28

    let scale: CGFloat
    let sides: IntroSides
    /// The page's own height: it goes on below the stage.
    let height: CGFloat

    init(stage: CGSize) {
        // 205 pt at each side for the labels, and tall enough to show who says the second line.
        let wide = (stage.width - 410) / Self.width
        let tall = (stage.height - Self.top) / 380
        let scale = max(0.7, min(1.15, wide, tall))
        self.scale = scale
        sides = IntroSides(stage: stage.width, picture: Self.width * scale)
        height = max(0, stage.height - Self.top) / scale + 20
    }

    private func down(_ y: CGFloat) -> CGFloat { (Self.top + y * scale).rounded() }

    /// The names on top, the avatar that was clicked, picking who it is in the open menu, and the name over the next line.
    var names: CGFloat { down(64) }
    var speaker: CGFloat { down(103) }
    var pick: CGFloat { down(153) }
    var next: CGFloat { down(209) }

    var lines: Path {
        var path = Path()
        for y in [speaker, next] {
            path.addLines([CGPoint(x: sides.left - 6, y: y), CGPoint(x: sides.leftEnd, y: y)])
        }
        for y in [names, pick] {
            path.addLines([CGPoint(x: sides.right + 6, y: y), CGPoint(x: sides.rightEnd, y: y)])
        }
        return path
    }
}

private struct IntroVoicesPicture: View {
    let place: VoicesPlace

    var body: some View {
        transcript
            .scaled(place.scale, from: CGSize(width: VoicesPlace.width, height: place.height))
            .offset(x: place.sides.left, y: VoicesPlace.top)
            .accessibilityHidden(true)
        IntroLines(path: place.lines)
        IntroLabel(sides: place.sides, atLeft: true, y: place.speaker, title: tr("Speaker", "참여자"),
                   note: tr("Click to say who it is.", "아이콘을 눌러 누구인지\n선택해 주세요."))
        IntroLabel(sides: place.sides, y: place.names, title: tr("Names on top", "위쪽 이름"),
                   note: tr("Click to change who it is, or show only this person.",
                            "눌러서 이름을 바꾸거나\n이 사람만 보기를 골라요."))
        IntroLabel(sides: place.sides, y: place.pick, title: tr("Voice", "목소리"),
                   note: tr("Learned as you pick the person.", "사람을 선택하면 함께 학습해요."))
        IntroLabel(sides: place.sides, atLeft: true, y: place.next, title: tr("From the next meeting", "다음 회의부터"),
                   note: tr("Names appear automatically.", "이름이 자동으로 표시돼요."))
    }

    private var transcript: some View {
        let team = Someone.team
        return VStack(alignment: .leading, spacing: 0) {
            Text(Someone.weekly).textRole(.title).frame(height: 24)
            HStack(spacing: 6) {
                chip(team[0])
                SpeakerChip(person: nil, name: unnamed, number: 2, action: {})
                chip(team[2])
            }
            .padding(.top, 12)
            .padding(.bottom, 14)
            IntroLine(speaker: nil, name: unnamed, time: "0:12",
                      text: tr("Onboarding is done. We went from five screens to three.",
                               "온보딩은 끝났습니다. 화면을 다섯 개에서 세 개로 줄였어요."))
                .frame(height: 106, alignment: .top)
                .overlay(alignment: .topLeading) { menu.offset(y: 32) }
                // The open menu hangs over what follows.
                .zIndex(1)
            IntroLine(speaker: team[0], name: team[0].name, time: "0:33",
                      text: tr("Great. What about the pricing page? Last week we were waiting on legal.",
                               "좋네요. 가격 페이지는요? 지난주에는 법무 검토를 기다리고 있었죠."))
        }
        .padding([.top, .horizontal], Space.standard)
        .frame(width: VoicesPlace.width, height: place.height, alignment: .topLeading)
        .raised(Palette.background, radius: 12)
    }

    private var unnamed: String { tr("Speaker 2", "참여자 2") }

    private func chip(_ person: Someone) -> some View {
        SpeakerChip(person: Person(name: person.name, colorIndex: person.color), name: person.name, number: 0, action: {})
    }

    /// What opens from the avatar, with the choice that picks the person lit.
    private var menu: some View {
        VStack(spacing: 0) {
            menuRow("pencil", tr("Choose person", "사람 선택"), hot: true)
            menuRow("text.alignleft", tr("Change this segment only", "이 구간만 바꾸기"))
        }
        .padding(4)
        .frame(width: 244)
        .raised(Palette.menu, radius: Radius.card)
    }

    private func menuRow(_ symbol: String, _ title: String, hot: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).textRole(.small).foregroundStyle(Palette.secondary).frame(width: 14)
            Text(title).textRole(.body).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(hot ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Something said, as in a transcript.
private struct IntroLine: View {
    /// Nil for a voice nobody named yet: its avatar was clicked.
    let speaker: Someone?
    let name: String
    let time: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let speaker {
                Avatar(initial: speaker.avatar.initial, color: Palette.person(speaker.color), size: 26, ring: .clear)
            } else {
                SpeakerAvatar(person: nil, number: 2, size: 26)
                    .overlay { Circle().inset(by: -3.5).strokeBorder(Palette.outline, lineWidth: 1.5) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(name).textRole(.section).foregroundStyle(speaker == nil ? Palette.secondary : Palette.text)
                    Text(time).textRole(.small).foregroundStyle(Palette.secondary)
                }
                Text(text)
                    .textRole(.transcript)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
