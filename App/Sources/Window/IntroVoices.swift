import DesignSystem
import SwiftUI
import TactCore

/// A transcript with a speaker's menu open on Learn voice.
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
        IntroNote(icon: "person.2", text: tr("To tag several people at once, go to People › Teach voices.",
                                             "여러 명을 한 번에 등록하려면 사람 › 목소리 학습을 이용해 보세요."))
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
    static let lowest: CGFloat = 224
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

    /// The names, Learn voice in the open menu, and the name over the first line.
    var speaker: CGFloat { down(64) }
    var learn: CGFloat { down(129) }
    var next: CGFloat { down(192) }

    var lines: Path {
        var path = Path()
        for y in [speaker, next] {
            path.addLines([CGPoint(x: sides.left - 6, y: y), CGPoint(x: sides.leftEnd, y: y)])
        }
        path.addLines([CGPoint(x: sides.right + 6, y: learn), CGPoint(x: sides.rightEnd, y: learn)])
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
                   note: tr("Click to assign a name.", "클릭해서 누구인지\n선택해 주세요."))
        IntroLabel(sides: place.sides, y: place.learn, title: tr("Learn voice", "목소리 학습"),
                   note: tr("Click the name again and choose Learn voice.", "이름을 다시 눌러\n목소리 학습을 선택해 주세요."))
        IntroLabel(sides: place.sides, atLeft: true, y: place.next, title: tr("From the next meeting", "다음 회의부터"),
                   note: tr("Names appear automatically.", "이름이 자동으로 표시돼요."))
    }

    private var transcript: some View {
        let team = Someone.team
        return VStack(alignment: .leading, spacing: 0) {
            Text(Someone.weekly).textRole(.title).frame(height: 24)
            HStack(spacing: 6) {
                chip(team[0])
                chip(team[1], open: true)
                    .overlay(alignment: .topLeading) { menu.offset(y: 31) }
                SpeakerChip(person: nil, name: tr("Speaker 3", "참여자 3"), number: 3, open: false, action: {})
            }
            // The open menu hangs over what follows.
            .zIndex(1)
            .padding(.top, 12)
            // The first line starts below what the labels beside it say about the menu.
            .padding(.bottom, 108)
            IntroLine(speaker: team[0], time: "0:03",
                      text: tr("Good morning. Let’s start with the launch plan. Alex, where are we with onboarding?",
                               "좋은 아침입니다. 이번 주 출시 일정부터 볼게요. 민준 님, 온보딩은 어디까지 됐나요?"))
            IntroLine(speaker: team[1], time: "0:12",
                      text: tr("Onboarding is done. We went from five screens to three, and the first test group finished in under a minute.",
                               "온보딩은 끝났습니다. 화면을 다섯 개에서 세 개로 줄였고, 첫 테스트 그룹이 1분 안에 마쳤어요."))
                .padding(.top, 14)
        }
        .padding([.top, .horizontal], Space.standard)
        .frame(width: VoicesPlace.width, height: place.height, alignment: .topLeading)
        .raised(Palette.background, radius: 12)
    }

    private func chip(_ person: Someone, open: Bool = false) -> some View {
        SpeakerChip(person: Person(name: person.name, colorIndex: person.color), name: person.name, number: 0, open: open, action: {})
    }

    private var menu: some View {
        VStack(spacing: 0) {
            menuRow("pencil", tr("Change person", "다른 사람으로 변경"), more: true)
            menuRow("waveform", tr("Learn voice", "목소리 학습"), hot: true)
        }
        .padding(4)
        .frame(width: 186)
        .raised(Palette.menu, radius: Radius.card)
    }

    private func menuRow(_ icon: String, _ title: String, more: Bool = false, hot: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).textRole(.small).foregroundStyle(Palette.secondary).frame(width: 14)
            Text(title).textRole(.body).lineLimit(1)
            Spacer(minLength: 0)
            if more {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(hot ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Something said, as in a transcript.
private struct IntroLine: View {
    let speaker: Someone
    let time: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Avatar(initial: speaker.avatar.initial, color: Palette.person(speaker.color), size: 26, ring: .clear)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(speaker.name).textRole(.section)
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
