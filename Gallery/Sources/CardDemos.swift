import DesignSystem
import SwiftUI

/// The popover's cards: the row going on to the next one while the arrow at its edge steps aside, the +
/// turning into a ×, and a card that folds open while what it holds is traded for something else.
struct CardsDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            CardRowStage()
            TurningStage()
            TradingStage()
        }
    }
}

private struct CardRowStage: View {
    @State private var place = 0
    @State private var moving = false
    @State private var moves = 0

    var body: some View {
        Stage(title: tr("The next card, and the arrow in its way", "다음 카드와 비켜 주는 화살표"),
              part: "Motion.cards · Motion.aside") {
            HStack(spacing: Space.medium) {
                PlayButton(label: tr("Previous", "이전"), symbol: "chevron.left") { go(-1) }
                PlayButton(label: tr("Next", "다음"), symbol: "chevron.right") { go(1) }
                ZStack {
                    ForEach(place - 3...place + 3, id: \.self) { index in
                        card(index)
                            .offset(x: CGFloat(index) * 206)
                            .transition(.identity)
                    }
                }
                .offset(x: CGFloat(-place) * 206)
                .frame(width: 232, height: 72)
                .overlay(alignment: .trailing) { arrow }
                .clipped()
            }
        }
    }

    private func card(_ index: Int) -> some View {
        Text(tr("Meeting \(index)", "회의 \(index)"))
            .textRole(.section)
            .foregroundStyle(Palette.text)
            .frame(width: 200, height: 72)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.card))
            .opacity(index == place ? 1 : 0.5)
    }

    private var arrow: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .light))
            .foregroundStyle(Palette.text)
            .opacity(moving ? 0 : 0.6)
            .offset(x: moving ? 3 : 0)
            .animation(moving ? Motion.aside : Motion.hover, value: moving)
    }

    /// As in the popover: the arrow is back once the last movement that was started has ended.
    private func go(_ step: Int) {
        moves += 1
        let move = moves
        moving = Motion.cards != nil
        withAnimation(Motion.cards) { place += step } completion: {
            if move == moves {
                moving = false
            }
        }
    }
}

private struct TurningStage: View {
    @State private var open = false

    var body: some View {
        Stage(title: tr("The + turns into a ×", "+가 ×로 돌아요"), part: "Motion.cards") {
            Button { open.toggle() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.text)
                    .frame(width: Metrics.control, height: Metrics.control)
                    .rotationEffect(.degrees(open ? 45 : 0))
                    .animation(Motion.cards, value: open)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressableIcon)
            .accessibilityLabel(open ? tr("Close", "닫기") : tr("Open", "열기"))
        }
    }
}

private struct TradingStage: View {
    @State private var open = false

    var body: some View {
        Stage(title: tr("A card trades what it holds while it folds", "카드가 접히면서 내용이 바뀌어요"),
              part: "Motion.trade · Motion.tradeOut · Motion.tradeIn · Motion.fold") {
            VStack(alignment: .leading, spacing: Space.small) {
                PlayButton(label: open ? tr("Close", "닫기") : tr("Open", "열기"), symbol: open ? "chevron.up" : "chevron.down") {
                    withAnimation(Motion.fold) { open.toggle() }
                }
                ZStack(alignment: .top) {
                    block(tr("Settings", "설정"), height: 48)
                        .opacity(open ? 0 : 1)
                        .animation(open ? Motion.swap : Motion.tradeIn, value: open)
                    if open {
                        block(tr("People", "사람"), height: 168)
                            .transition(Motion.trade)
                    }
                }
                .padding(Space.medium)
                .frame(width: 268, height: open ? 192 : 72, alignment: .top)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.card))
                .clipShape(RoundedRectangle(cornerRadius: Radius.card))
            }
        }
    }

    private func block(_ title: String, height: CGFloat) -> some View {
        Text(title)
            .textRole(.body)
            .foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.row))
    }
}
