import DesignSystem
import SwiftUI
import TactCore

/// The pictures on the first run's cards: small, still copies of the app, in its language and colors.
/// The people and meetings in them are made up.
struct IntroStage<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .topLeading) { content() }
            .frame(width: IntroMetrics.width, height: height, alignment: .topLeading)
            .background(Palette.sidebar)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.hairline))
            // A picture of the app, not the app.
            .allowsHitTesting(false)
    }
}

/// A thin line from a part of a picture to what it is. `y` is the line's.
private struct IntroLabel: View {
    let y: CGFloat
    let title: String
    let note: String
    /// How far the words sit above their line, where the note takes two lines and another label follows.
    var raised: CGFloat = 0

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Rectangle().fill(Palette.outline).frame(width: 20, height: 1).padding(.top, 8 + raised)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).textRole(.section)
                Text(note)
                    .textRole(.secondary)
                    .lineSpacing(1)
                    .foregroundStyle(Palette.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 160, alignment: .leading)
        }
        .offset(x: 326, y: y - 8 - raised)
        .accessibilityElement(children: .combine)
    }
}

/// Someone in the pictures.
private struct Someone {
    let name: String
    let color: Int
    private let id = UUID()

    var avatar: AvatarStack.Item { .init(id: id, initial: String(name.prefix(1)), colorIndex: color) }

    @MainActor static var team: [Someone] {
        [
            Someone(name: tr("Nina", "지수"), color: 0),
            Someone(name: tr("Alex", "민준"), color: 1),
            Someone(name: tr("Daniel", "도윤"), color: 2),
            Someone(name: tr("Sora", "서연"), color: 3),
        ]
    }

    @MainActor static var me: Someone { Someone(name: tr("Me", "나"), color: 7) }
    @MainActor static var colleague: Someone { Someone(name: tr("Priya", "하윤"), color: 4) }
}

@MainActor private var weekly: String { tr("Weekly sync", "주간 회의") }

/// A window or panel in a picture: an edge and a soft shadow.
private struct Raised: ViewModifier {
    let color: Color
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content
            .background(color, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.popoverEdge))
            .background(shape.fill(color).shadow(color: .black.opacity(0.2), radius: 9, y: 4))
    }
}

private extension View {
    func raised(_ color: Color, radius: CGFloat) -> some View {
        modifier(Raised(color: color, radius: radius))
    }
}

// MARK: Recording

/// The popover, part by part.
struct IntroControls: View {
    var body: some View {
        IntroPage(title: tr("Record from the menu bar", "메뉴 막대에서 바로 녹음해요"),
                  note: tr("Click the Tact icon in the menu bar to open this panel from any app.",
                           "어느 앱에서나 화면 상단의 Tact 아이콘을 누르면 이 창이 열려요.")) {
            IntroStage(height: 362) {
                popover.offset(x: 20, y: Self.top).accessibilityHidden(true)
                presentationMode
                label(54, tr("Meeting", "회의"), tr("Swipe to switch, or click + to add.", "좌우로 넘겨 선택하고, +로 추가해요."), raised: 14)
                label(96, tr("People", "참여자"), tr("Choose people or a group.", "사람이나 그룹을 선택해요."))
                label(144, tr("Mode, language, save to", "방식, 언어, 저장 위치"), Self.cycles)
                label(214, tr("Record", "녹음"), tr("⌥⇧R works too.", "⌥⇧R을 눌러도 돼요."))
                label(261, tr("When to transcribe", "변환 시점"), Self.cycles)
            }
        }
    }

    /// Where the popover begins, under the line about its first button.
    private static let top: CGFloat = 54
    private static var cycles: String { tr("Each click changes it.", "누를 때마다 바뀌어요.") }

    /// `y` is in the popover.
    private func label(_ y: CGFloat, _ title: String, _ note: String, raised: CGFloat = 0) -> some View {
        IntroLabel(y: Self.top + y, title: title, note: note, raised: raised)
    }

    /// Its button is at the popover's left, so its line comes from above.
    @ViewBuilder private var presentationMode: some View {
        Rectangle().fill(Palette.outline).frame(width: 1, height: 32).offset(x: 51, y: 36)
        HStack(alignment: .firstTextBaseline, spacing: Space.small) {
            Text(tr("Presentation Mode", "발표 모드")).textRole(.section)
            Text(tr("Hides the menu bar while you record.", "녹음하는 동안 메뉴 막대를 숨겨요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
        }
        .offset(x: 40, y: 14)
        .accessibilityElement(children: .combine)
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 4) {
                    ScreenIcon(filled: false).opacity(0.5).frame(width: 28, height: 28)
                    LinesIcon(filled: false).opacity(0.5).frame(width: 28, height: 28)
                }
                Spacer()
                Image(systemName: "plus").font(.system(size: 15)).frame(width: 28, height: 28).opacity(0.75)
            }
            .padding(.horizontal, 1)
            .padding(.top, -4)
            .padding(.bottom, -6)
            cards
            MiniWave(scale: 1.25)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Palette.faint, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.outline, lineWidth: 1.5))
                // 12 pt under the card.
                .padding(.top, -2)
            HStack {
                Image(systemName: "square.grid.2x2").font(.system(size: 15)).frame(width: 30, height: 30).opacity(0.75)
                Spacer()
                Text(TranscriptionTiming.immediately.title(.current)).textRole(.secondary).foregroundStyle(Palette.secondary)
                Spacer()
                Image(systemName: "power").font(.system(size: 14)).frame(width: 30, height: 30).opacity(0.75)
            }
            .padding(.top, -2)
        }
        .padding(Space.standard)
        .frame(width: PopoverRoot.width)
        .raised(Palette.background, radius: 14)
    }

    /// The shown meeting between its neighbours, whose edges the popover's own edge cuts off.
    private var cards: some View {
        HStack(spacing: MeetingStrip.step - MeetingFace.width) {
            neighbour
            card
            neighbour
        }
        .frame(width: PopoverRoot.width)
        // Past the popover's padding, to its edges.
        .padding(.horizontal, (MeetingFace.width - PopoverRoot.width) / 2)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(weekly).font(.system(size: 17, weight: .semibold)).kerning(-0.2).frame(height: 20)
            HStack(spacing: 7) {
                AvatarStack(Someone.team.map(\.avatar), ring: Palette.tile)
                Text(AppLanguage.people(4)).textRole(.secondary).foregroundStyle(Palette.secondary)
            }
            .frame(height: 28)
            HStack(spacing: 6) {
                SettingFace(icon: PopoverModel.TileKind.mode.icon, value: MeetingMode.auto.title(.current))
                SettingFace(icon: PopoverModel.TileKind.language.icon, value: tr("Automatic", "자동"))
                SettingFace(icon: PopoverModel.TileKind.folder.icon, value: SavePlace.tactName)
            }
            .padding(.top, 10)
        }
        .padding([.top, .horizontal], 14)
        .frame(width: MeetingFace.width, height: CardShape.settings.height, alignment: .top)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Only its edge is seen, and nothing is written there.
    private var neighbour: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Palette.tile)
            .frame(width: MeetingFace.width, height: CardShape.settings.height)
            .opacity(0.5)
    }
}

/// The two choices worth knowing: how the meeting is held, and when it is transcribed.
struct IntroChoices: View {
    /// The ones to pick by hand. Automatic is in the note: it is one of these in the end.
    private static let modes: [MeetingMode] = [.inPerson, .online, .hybrid]

    var body: some View {
        IntroPage(title: tr("Pick what fits your meeting", "회의 방식에 맞게 선택해요"),
                  note: tr("Automatic detects in-person vs. online meetings for you, or pick a mode before recording.",
                           "‘자동’으로 두면 대면·온라인 회의를 알아서 구분해요. 녹음 전에 직접 선택할 수도 있어요.")) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Self.modes, id: \.self) { mode in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 9) { picture(of: mode) }
                            .frame(maxWidth: .infinity)
                            .frame(height: 104)
                            .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
                            .accessibilityHidden(true)
                        Text(mode.title(.current)).font(.system(size: 14, weight: .semibold)).padding(.top, 11)
                        Text(what(mode))
                            .textRole(.secondary)
                            .lineSpacing(3)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            Hairline().padding(.top, 20).padding(.bottom, 14)
            Text(tr("When to transcribe", "변환 시점")).font(.system(size: 14, weight: .semibold)).padding(.bottom, 8)
            ForEach(TranscriptionTiming.allCases, id: \.self) { timing in
                HStack(spacing: 0) {
                    Text(timing.title(.current)).fontWeight(.medium).frame(width: 96, alignment: .leading)
                    Text(when(timing)).foregroundStyle(Palette.secondary)
                }
                .textRole(.secondary)
                .frame(height: 24)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func picture(of mode: MeetingMode) -> some View {
        let team = Someone.team
        switch mode {
        case .inPerson:
            people(team[0], team[1])
            Laptop(width: 54, height: 38) { MiniWave(scale: 1.2) }
            people(team[2], team[3])
        case .auto, .online:
            people(Someone.me)
            Laptop(width: 84, height: 54) { ForEach(team.dropFirst(), id: \.color) { avatar($0, 20) } }
        case .hybrid:
            people(Someone.me, Someone.colleague)
            Laptop(width: 72, height: 54) { ForEach([team[1], team[3]], id: \.color) { avatar($0, 20) } }
        }
    }

    private func people(_ people: Someone...) -> some View {
        VStack(spacing: 5) {
            ForEach(people, id: \.color) { avatar($0, 24) }
        }
    }

    private func avatar(_ person: Someone, _ size: CGFloat) -> some View {
        Avatar(initial: person.avatar.initial, color: Palette.person(person.color), size: size, ring: .clear)
    }

    private func what(_ mode: MeetingMode) -> String {
        switch mode {
        case .auto: tr("In person or online, told by itself.", "대면인지 온라인인지\n알아서 구분해요.")
        case .inPerson: tr("Everyone in one room.\nRecords your microphone only.", "같은 공간에 모였을 때\n마이크로만 녹음해요.")
        case .online: tr("On Zoom or Meet.\nRecords remote audio too.", "Zoom·Meet 등 화상 회의일 때\n상대방 소리도 함께 녹음해요.")
        case .hybrid: tr("Some in the room, some online.\nRecords both mic and system audio.", "대면과 온라인이 섞였을 때\n마이크와 시스템 오디오를 모두 녹음해요.")
        }
    }

    private func when(_ timing: TranscriptionTiming) -> String {
        switch timing {
        case .immediately: tr("Starts as soon as you stop recording.", "녹음을 멈추면 바로 변환해요.")
        case .onReturn: tr("Close your Mac and go. Starts when you reopen it.", "MacBook을 닫고 이동해도 돼요. 다시 열면 변환을 시작해요.")
        case .manual: tr("Starts only when you click Transcribe.", "변환 버튼을 직접 누를 때만 변환해요.")
        }
    }
}

private struct Laptop<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let screen: () -> Content

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 7)
        VStack(spacing: 0) {
            HStack(spacing: 4) { screen() }
                .frame(width: width, height: height)
                .background(Palette.tile, in: shape)
                .overlay(shape.strokeBorder(Palette.outline, lineWidth: 1.5))
            UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4)
                .fill(Palette.outline)
                .frame(width: width + 16, height: 4)
        }
    }
}

// MARK: Voices

/// A transcript with a speaker's menu open on Learn voice.
struct IntroVoices: View {
    var body: some View {
        IntroPage(title: tr("Tag each voice once", "목소리는 한 번만 등록하세요"),
                  note: tr("Tact separates speakers automatically—just label who's who the first time.",
                           "누가 말했는지는 Tact가 알아서 구분해요. 처음 한 번만 누구인지 지정해 주세요.")) {
            IntroStage(height: 290) {
                transcript.offset(x: 20, y: 20).accessibilityHidden(true)
                IntroLabel(y: 84, title: tr("Speaker", "참여자"), note: tr("Click to assign a name.", "클릭해서 누구인지 선택해 주세요."))
                IntroLabel(y: 149, title: tr("Learn voice", "목소리 학습"),
                           note: tr("Click the name again and choose Learn voice.", "이름을 다시 눌러\n목소리 학습을 선택해 주세요."))
                IntroLabel(y: 212, title: tr("From the next meeting", "다음 회의부터"),
                           note: tr("Names appear automatically.", "이름이 자동으로 표시돼요."))
            }
            .padding(.bottom, Space.standard)
            IntroNote(icon: "person.2", text: tr("To tag several people at once, go to People › Teach voices.",
                                                 "여러 명을 한 번에 등록하려면 사람 › 목소리 학습을 이용해 보세요."))
            IntroNote(icon: "waveform", text: tr("Tact stores a voice print, not an audio recording.",
                                                 "실제 녹음이 아니라 목소리 특징만 저장해요."))
        }
    }

    private var transcript: some View {
        let team = Someone.team
        return IntroPanel {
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
            IntroLine.first
        }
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

/// A transcript's page. It goes on below the picture.
private struct IntroPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(weekly).textRole(.title)
            content()
        }
        .padding([.top, .horizontal], Space.standard)
        .frame(width: 300, height: 320, alignment: .topLeading)
        .raised(Palette.background, radius: 12)
    }
}

// MARK: Plugins

/// The services that can write a summary, and that each meeting can have its own.
struct IntroPlugins: View {
    /// The one that needs the most setting up comes last.
    private var kinds: [Plugin.Kind] { Plugin.Kind.allCases.filter { $0 != .api } + [.api] }

    var body: some View {
        IntroPage(title: tr("Get a summary too", "요약도 받아 보세요"),
                  note: tr("Sends your transcript to a service you connect. Nothing is sent until you add a plugin.",
                           "선택한 서비스로 대화 내용을 보내 요약을 만들어요. 플러그인을 추가하기 전에는 아무것도 전송하지 않아요.")) {
            Hairline()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(kinds, id: \.self) { kind in
                    HStack(spacing: Space.medium) {
                        PluginMark(name: kind.title, kind: kind)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title).textRole(.section)
                            Text(kind.note).textRole(.secondary).foregroundStyle(Palette.secondary)
                        }
                        .lineLimit(1)
                    }
                    .frame(height: 42)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, Space.small)
            Hairline()
            Text(tr("Different for each meeting", "회의마다 다르게"))
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 14)
                .padding(.bottom, Space.tight)
            example(weekly, "Codex", .whenReady, tr("Summarizes once title and names are set.", "제목과 참여자 이름이 정해지면 요약해요."))
            example(tr("Customer call", "고객 미팅"), "Alli", .immediately, tr("Summarizes as soon as transcription finishes.", "변환이 끝나면 바로 요약해요."))
            example(tr("Hiring sync", "채용 회의"), "Codex", .manual, tr("Summarizes only when you click Summarize.", "요약 버튼을 직접 누를 때만 요약해요."))
            Text(tr("Add plugins anytime from Plugins in the sidebar.", "설정이 끝나면 사이드바 › 플러그인에서 추가할 수 있어요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.top, 10)
        }
    }

    private func example(_ meeting: String, _ plugin: String, _ auto: SummaryAuto, _ meaning: String) -> some View {
        HStack(spacing: 0) {
            Text(meeting).font(.system(size: 13, weight: .medium)).frame(width: 104, alignment: .leading)
            Text(plugin).foregroundStyle(Palette.secondary).frame(width: 52, alignment: .leading)
            Text(auto.title(.current)).fontWeight(.medium).frame(width: 84, alignment: .leading)
            Text(meaning).foregroundStyle(Palette.secondary)
        }
        .textRole(.secondary)
        .lineLimit(1)
        .frame(height: 28)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Ready

/// Where Tact's icon is.
struct IntroMenuBarPicture: View {
    var body: some View {
        IntroStage(height: 120) {
            HStack(spacing: 14) {
                Spacer()
                Image("MenuBarIcon")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .frame(width: 28, height: 20)
                    .background(Palette.control, in: RoundedRectangle(cornerRadius: 5))
                    // Down to the words under the menu bar.
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Palette.outline).frame(width: 1, height: 24).offset(y: 33)
                    }
                Image(systemName: "magnifyingglass").textRole(.secondary).foregroundStyle(Palette.secondary)
                Text(verbatim: "10:00").font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 14)
            .frame(height: 26)
            .background(Palette.background)
            .overlay(alignment: .bottom) { Hairline() }
            .accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 2) {
                Text(tr("Tact is always up here", "Tact는 항상 여기 있어요")).textRole(.section)
                Text(tr("Closing this window doesn’t quit it.", "이 창을 닫아도 꺼지지 않아요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.trailing, Space.large)
            .frame(width: IntroMetrics.width, alignment: .trailing)
            .offset(y: 62)
            .accessibilityElement(children: .combine)
        }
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

    static var first: IntroLine {
        IntroLine(speaker: Someone.team[0], time: "0:03",
                  text: tr("Good morning. Let’s start with the launch plan. Alex, where are we with onboarding?",
                           "좋은 아침입니다. 이번 주 출시 일정부터 볼게요. 민준 님, 온보딩은 어디까지 됐나요?"))
    }
}
