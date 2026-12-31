import DesignSystem
import SwiftUI
import TactCore

/// The popover, part by part.
struct IntroControls: View {
    var body: some View {
        IntroPage(title: tr("Record from the menu bar", "메뉴 막대에서 바로 녹음해요"),
                  note: tr("Click the Tact icon in the menu bar to open this panel from any app.",
                           "어느 앱에서나 화면 상단의 Tact 아이콘을 누르면 이 창이 열려요.")) {
            IntroStage { IntroRecorderPicture(place: RecorderPlace(stage: $0)) }
                .frame(minHeight: RecorderPlace.lowest, maxHeight: .infinity)
        }
    }
}

/// Where the popover's copy, its labels and their lines are on a stage.
@MainActor
private struct RecorderPlace {
    /// The least height with room for every label at the smallest scale.
    static let lowest: CGFloat = 320

    let scale: CGFloat
    let sides: IntroSides
    /// The popover's top edge.
    let top: CGFloat

    init(stage: CGSize) {
        // 205 pt at each side for the labels, and one line of words above and below.
        let wide = (stage.width - 410) / IntroPopover.size.width
        let tall = (stage.height - 100) / IntroPopover.size.height
        let scale = max(0.7, min(1.15, wide, tall))
        self.scale = scale
        sides = IntroSides(stage: stage.width, picture: IntroPopover.size.width * scale)
        top = ((stage.height - IntroPopover.size.height * scale) / 2).rounded()
    }

    /// A place in the popover, on the stage.
    private func down(_ y: CGFloat) -> CGFloat { (top + y * scale).rounded() }
    private func across(_ x: CGFloat) -> CGFloat { sides.left + (x * scale).rounded() }

    // MARK: Labels

    var presentation: CGFloat { down(26) }
    /// Clear of the label above it, whose note takes two lines.
    var people: CGFloat { max(down(97), presentation + 58) }
    var open: CGFloat { down(261) }

    var meeting: CGFloat { down(70) }
    var settings: CGFloat { max(down(144), meeting + 58) }
    var record: CGFloat { down(214) }

    /// The words above the popover begin a little before their line.
    var live: CGPoint { CGPoint(x: across(63) - 10, y: top - 42) }
    /// The words below it are centered on theirs.
    var timing: CGFloat { bottom + 23 }

    // MARK: Lines

    private var bottom: CGFloat { down(IntroPopover.size.height) }

    /// All of them straight. The second icon has the first one beside it and the timing word has the power button,
    /// so their lines go up and down.
    var lines: Path {
        var path = Path()
        for y in [presentation, people, open] {
            path.addLines([CGPoint(x: sides.left - 6, y: y), CGPoint(x: sides.leftEnd, y: y)])
        }
        for y in [meeting, settings, record] {
            path.addLines([CGPoint(x: sides.right + 6, y: y), CGPoint(x: sides.rightEnd, y: y)])
        }
        path.addLines([CGPoint(x: across(63), y: top - 18), CGPoint(x: across(63), y: down(16))])
        path.addLines([CGPoint(x: across(150), y: down(274)), CGPoint(x: across(150), y: bottom + 18)])
        return path
    }
}

private struct IntroRecorderPicture: View {
    @Environment(AppSettings.self) private var settings
    let place: RecorderPlace

    var body: some View {
        IntroPopover()
            .scaled(place.scale, from: IntroPopover.size)
            .offset(x: place.sides.left, y: place.top)
        IntroLines(path: place.lines)
        IntroLineLabel(title: tr("Live captions", "실시간 자막"),
                       note: tr("Shows what is said as you record.", "녹음하는 동안 말하는 내용이 바로 글로 나와요."))
            .offset(x: place.live.x, y: place.live.y)
        left
        right
        IntroLineLabel(title: tr("When to transcribe", "변환 시점"), note: Self.cycles)
            .frame(maxWidth: .infinity)
            .offset(y: place.timing)
    }

    private static var cycles: String { tr("Each click changes it.", "누를 때마다 바뀌어요.") }

    @ViewBuilder private var left: some View {
        IntroLabel(sides: place.sides, atLeft: true, y: place.presentation, title: tr("Presentation Mode", "발표 모드"),
                   note: tr("Hides the menu bar while you record.", "녹음하는 동안\n메뉴 막대를 숨겨요."))
        IntroLabel(sides: place.sides, atLeft: true, y: place.people, title: tr("People", "참여자"),
                   note: tr("Choose people or a group.", "사람이나 그룹을 선택해요."))
        IntroLabel(sides: place.sides, atLeft: true, y: place.open, title: tr("Open Tact", "Tact 열기"),
                   note: tr("Your notes and settings.", "기록과 설정을 볼 수 있어요."))
    }

    @ViewBuilder private var right: some View {
        let shortcut = settings.recordShortcut.title
        IntroLabel(sides: place.sides, y: place.meeting, title: tr("Meeting", "회의"),
                   note: tr("Swipe to switch, or click + to add.", "좌우로 넘겨 선택하고,\n+로 추가해요."))
        IntroLabel(sides: place.sides, y: place.settings, title: tr("Mode, language, save to", "방식, 언어, 저장 위치"), note: Self.cycles)
        IntroLabel(sides: place.sides, y: place.record, title: tr("Record", "녹음"),
                   note: tr("\(shortcut) works too.", "\(shortcut) 키를 눌러도 돼요."))
    }
}

/// What a line above or below the popover leads to, in one line of words.
private struct IntroLineLabel: View {
    let title: String
    let note: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.small) {
            Text(title).textRole(.section)
            Text(note).textRole(.secondary).foregroundStyle(Palette.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// A copy of the popover as it waits to record.
struct IntroPopover: View {
    /// What the parts below add up to.
    static let size = CGSize(width: PopoverRoot.width, height: 292)

    var body: some View {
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
                Text(TranscriptionTiming.immediately.title(.current)).textRole(.secondary).foregroundStyle(Palette.secondary).offset(y: 0.5)
                Spacer()
                Image(systemName: "power").font(.system(size: 13)).frame(width: 30, height: 30).opacity(0.75)
            }
            .padding(.top, -2)
        }
        .padding(Space.standard)
        .frame(width: PopoverRoot.width)
        .raised(Palette.background, radius: 14)
        .accessibilityHidden(true)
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
            Text(Someone.weekly).font(.system(size: 17, weight: .semibold)).kerning(-0.2).frame(height: 20)
            HStack(spacing: 7) {
                AvatarStack(Someone.team.map(\.avatar), ring: Palette.tile)
                Text(AppLanguage.people(4, others: nil, nobody: "")).textRole(.secondary).foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
                FoldArrow(isOpen: true).foregroundStyle(Palette.secondary)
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
