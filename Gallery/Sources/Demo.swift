import DesignSystem
import SwiftUI

/// What the gallery shows, in the order of its list. A new moving part of the design system gets a case
/// here and a view of its own.
enum Demo: CaseIterable, Identifiable {
    case timings, press, highlight, segmented, menu, appearing, rows, pageSlide, nextValue, cards, growing, drawer, pill, symbols, spinner

    var id: Self { self }

    var title: String {
        switch self {
        case .timings: tr("Timings", "타이밍 표")
        case .press: tr("Press", "누름")
        case .highlight: tr("List highlight", "목록 하이라이트")
        case .segmented: tr("Segmented control", "선택 막대")
        case .menu: tr("Menu", "메뉴")
        case .appearing: tr("Appearing", "나타남")
        case .rows: tr("Rows and openings", "목록과 제자리 열림")
        case .pageSlide: tr("Page slide", "화면 밀기")
        case .nextValue: tr("Next value", "다음 값")
        case .cards: tr("Popover cards", "팝오버 카드")
        case .growing: tr("Growing button", "커지는 버튼")
        case .drawer: tr("Live captions panel", "실시간 자막 패널")
        case .pill: tr("Voice typing", "음성 입력")
        case .symbols: tr("Symbols and numbers", "기호와 숫자")
        case .spinner: tr("Spinner", "스피너")
        }
    }

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .timings: TimingTable()
        case .press: PressDemo()
        case .highlight: HighlightDemo()
        case .segmented: SegmentedDemo()
        case .menu: MenuDemo()
        case .appearing: AppearingDemo()
        case .rows: RowsDemo()
        case .pageSlide: PageSlideDemo()
        case .nextValue: NextValueDemo()
        case .cards: CardsDemo()
        case .growing: GrowingDemo()
        case .drawer: DrawerDemo()
        case .pill: PillDemo()
        case .symbols: SymbolsDemo()
        case .spinner: SpinnerDemo()
        }
    }
}

/// One demo on its quiet stage: what it shows, and the part of the design system that plays it.
struct Stage<Content: View>: View {
    let title: String
    let part: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                Text(title)
                    .textRole(.section)
                    .foregroundStyle(Palette.text)
                Text(part)
                    .font(.system(size: TextRole.small.size, design: .monospaced))
                    .foregroundStyle(Palette.secondary)
            }
            content
                .padding(Space.standard)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.faint, in: RoundedRectangle(cornerRadius: Radius.card))
                .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline) }
        }
    }
}

/// The small round button that plays a demo, or steps it. Its label is what VoiceOver reads and what
/// shows when the pointer rests on it.
struct PlayButton: View {
    var label = tr("Play", "재생")
    var symbol = "play.fill"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(width: Metrics.control, height: Metrics.control)
                .background(Palette.control, in: Circle())
        }
        .buttonStyle(.pressableIcon)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// A plain filled button face for something to press or to show.
struct Face: View {
    let title: String

    var body: some View {
        Text(title)
            .textRole(.body, emphasized: true)
            .foregroundStyle(Palette.buttonForeground)
            .padding(.horizontal, 14)
            .frame(height: Metrics.control)
            .background(Palette.buttonBackground, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}
