import DesignSystem
import SwiftUI

/// Live text at the screen's edge: the handle and the panel it pulls out, and the text rolling up for
/// a new line, under who says it.
struct DrawerDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            DrawerSlideStage()
            RollStage()
        }
    }
}

private struct DrawerSlideStage: View {
    @State private var state = DrawerState(stage: .closed)
    @State private var side = DrawerPlace.Side.right
    private static let screen = CGRect(x: 0, y: 0, width: 460, height: 300)

    var body: some View {
        let geometry = DrawerGeometry(screen: Self.screen, menuBar: 0, place: DrawerPlace(side: side, height: 0.46))
        let canvas = geometry.canvas
        Stage(title: tr("The handle and its panel, one piece", "손잡이와 패널이 한 덩어리로 움직여요"),
              part: "Drawer · Motion.drawer · Motion.drawerIn · Motion.drawerOut · Motion.grip") {
            VStack(alignment: .leading, spacing: Space.medium) {
                HStack(spacing: Space.medium) {
                    PlayButton(label: state.stage == .open ? tr("Close", "닫기") : tr("Open", "열기")) { state.stage == .open ? close() : open() }
                    PlayButton(label: tr("Grow the handle", "손잡이 키우기"), symbol: "hand.point.up.left") { state.isHeld.toggle() }
                    PlayButton(label: state.stage == .away ? tr("Bring it in", "들여오기") : tr("Send it away", "내보내기"),
                               symbol: "arrow.right.to.line") { leaveOrReturn() }
                    Segmented(selection: $side, options: [.left, .right]) { $0 == .left ? tr("Left", "왼쪽") : tr("Right", "오른쪽") }
                }
                Drawer(geometry, state: state) {
                    Text(tr("Let's open on Monday morning.", "월요일 오전에 열게요."))
                }
                .offset(x: canvas.minX, y: Self.screen.maxY - canvas.maxY)
                .frame(width: Self.screen.width, height: Self.screen.height, alignment: .topLeading)
                .background(Palette.sidebar)
                .clipped()
            }
        }
    }

    /// As the app does it: the panel is there unseen first, so that its way has a start.
    private func open() {
        state.hasPanel = true
        Task {
            state.stage = .open
            state.showsPanel = true
        }
    }

    private func close() {
        state.showsPanel = false
        guard Motion.drawer == nil else {
            state.stage = .closed
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(Motion.drawerInSeconds))
            state.stage = .closed
        }
    }

    private func leaveOrReturn() {
        state.showsPanel = false
        state.stage = state.stage == .away ? .closed : .away
    }
}

private struct RollStage: View {
    private struct Line {
        var speaker: Int
        var text: String
    }

    @State private var count = 3
    @State private var isKnown = false
    private let lines = [
        Line(speaker: 1, text: tr("Are we done with onboarding this week?", "그럼 온보딩은 이번 주에 끝나는 거죠?")),
        Line(speaker: 2, text: tr("Yes, by Friday.", "네, 금요일까지 마무리할게요.")),
        Line(speaker: 2, text: tr("The pricing page still needs a review.", "가격 페이지는 검토가 남았어요.")),
        Line(speaker: 1, text: tr("When will that be done?", "검토는 언제쯤 끝나요?")),
        Line(speaker: 2, text: tr("Next Wednesday at the earliest.", "빨라도 다음 주 수요일이에요.")),
    ]

    var body: some View {
        let first = max(0, count - 8)
        Stage(title: tr("A new line rolls the text up, a number turns into a name", "새 줄이 오면 글이 올라가고, 번호가 이름으로 바뀌어요"),
              part: "Motion.roll · Motion.line · FadingText") {
            HStack(alignment: .top, spacing: Space.medium) {
                PlayButton(label: tr("Next line", "다음 줄"), symbol: "text.append") { count += 1 }
                PlayButton(label: tr("Tell who it is", "누구인지 알려 주기"), symbol: "person.fill.questionmark") { isKnown.toggle() }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(first..<count, id: \.self) { index in
                        let line = lines[index % lines.count]
                        let isSame = index > first && lines[(index - 1) % lines.count].speaker == line.speaker
                        VStack(alignment: .leading, spacing: 1) {
                            if !isSame {
                                FadingText(name(of: line.speaker))
                                    .font(.system(size: TextRole.small.size, weight: .medium))
                                    .foregroundStyle(Palette.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 14)
                                    .opacity(0.55)
                            }
                            Text(line.text)
                                .textRole(.body)
                                .foregroundStyle(Palette.text)
                                .frame(height: 20)
                                .opacity(index == count - 1 ? 0.95 : 0.68)
                                .animation(Motion.line, value: count)
                        }
                        .padding(.top, isSame ? 3 : 9)
                        .transition(Motion.arrival)
                    }
                }
                .frame(width: 300, height: 160, alignment: .bottomLeading)
                .clipped()
                .animation(Motion.roll, value: count)
            }
        }
    }

    private func name(of speaker: Int) -> String {
        isKnown && speaker == 2 ? tr("Minsu Kim", "김민수") : tr("Speaker \(speaker)", "참여자 \(speaker)")
    }
}
