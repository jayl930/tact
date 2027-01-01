import DesignSystem
import SwiftUI

/// Live text on the screen: the panel, the bar beside it and the tab it is folded into, and the text rolling
/// up for a new line, under who says it.
struct DrawerDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            DrawerSlideStage()
            RollStage()
        }
    }
}

private struct DrawerSlideStage: View {
    @State private var state = DrawerState(part: .panel)
    @State private var place = DrawerPlace.usual
    private static let geometry = DrawerGeometry(screen: CGRect(x: 0, y: 0, width: 460, height: 300), menuBar: 0)

    var body: some View {
        let screen = Self.geometry.screen
        let canvas = state.canvas(around: frame)
        Stage(title: tr("The panel folds into a tab at the edge", "패널이 화면 끝의 탭으로 접혀요"),
              part: "Drawer · Motion.drawer · Motion.drawerIn · Motion.drawerOut · Motion.grip") {
            VStack(alignment: .leading, spacing: Space.medium) {
                HStack(spacing: Space.medium) {
                    PlayButton(label: place.isFolded ? tr("Open", "열기") : tr("Fold", "접기")) { fold() }
                    PlayButton(label: tr("Show the bar", "막대 보이기"), symbol: "hand.point.up.left") { state.isHeld.toggle() }
                    PlayButton(label: tr("Grow the bar", "막대 키우기"), symbol: "arrow.up.and.down") { state.isOnBar.toggle() }
                    PlayButton(label: tr("Push it out", "밀어내기"), symbol: "circle.lefthalf.filled") { state.isPushedOut.toggle() }
                    Segmented(selection: side, options: [.left, .right]) { $0 == .left ? tr("Left", "왼쪽") : tr("Right", "오른쪽") }
                }
                Drawer(state) {
                    Text(tr("Let's open on Monday morning.", "월요일 오전에 열게요."))
                }
                .frame(width: canvas.width, height: canvas.height)
                .offset(x: canvas.minX, y: screen.maxY - canvas.maxY)
                .frame(width: screen.width, height: screen.height, alignment: .topLeading)
                .background(Palette.sidebar)
                .clipped()
            }
        }
    }

    private var frame: CGRect {
        state.part == .panel ? Self.geometry.panel(at: place) : Self.geometry.tab(at: place)
    }

    private var side: Binding<DrawerPlace.Side> {
        Binding {
            state.side
        } set: { side in
            place = DrawerPlace(across: side == .left ? 0 : 1, height: place.height, isFolded: place.isFolded)
            state = DrawerState(part: state.part, side: side)
        }
    }

    /// As the app does it: what is there goes past the edge, and the other comes in from there. It is drawn
    /// past the edge first, so that its way has a start.
    private func fold() {
        place.isFolded.toggle()
        let part: DrawerState.Part = place.isFolded ? .tab : .panel
        state.way = Self.geometry.way(of: frame)
        Task {
            if Motion.drawer != nil {
                state.isOut = false
            }
            state.isShown = false
            try? await Task.sleep(for: .seconds(Motion.drawer != nil ? Motion.drawerSeconds : Motion.drawerInSeconds))
            var next = DrawerState(part: part, side: state.side)
            next.isOut = false
            next.isShown = false
            state = next
            state.way = Self.geometry.way(of: frame)
            // The next turn alone may come before that is drawn.
            try? await Task.sleep(for: .milliseconds(20))
            state.isOut = true
            state.isShown = true
        }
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
