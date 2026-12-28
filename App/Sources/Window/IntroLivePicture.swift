import AppKit
import DesignSystem
import SwiftUI

/// Live captions beside a call, and how to turn them on, open and move them.
struct IntroLive: View {
    var body: some View {
        IntroPage(title: tr("See live captions during a meeting", "회의 중에 실시간 자막을 볼 수 있어요"),
                  note: tr("See who is saying what while you record. Captions are made on this Mac.",
                           "누가 무슨 말을 하는지 녹음하는 동안 바로 보여요. 자막도 이 Mac 안에서 만들어요.")) {
            IntroStage { IntroLivePicture(place: LivePlace(stage: $0)) }
                .frame(minHeight: LivePlace.lowest, maxHeight: .infinity)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: IntroMetrics.beside) {
                turnOn
                IntroColumn(title: tr("Open", "열기"),
                            note: tr("A tab appears at the edge of the screen while you record. "
                                        + "Click it to open the captions, and again to close them.",
                                     "녹음을 시작하면 화면 가장자리에 탭이 생겨요. 누르면 자막이 열리고, 다시 누르면 닫혀요."))
                IntroColumn(title: tr("Move", "옮기기"),
                            note: tr("Drag the tab up, down, or to the other side of the screen.", "탭을 위아래로 끌거나 화면 반대쪽으로 옮길 수 있어요."))
            }
            .padding(.top, 18)
        }
    }

    /// The icon to click is in the sentence, where its name is.
    private var turnOn: some View {
        let before = tr("Click the lines icon", "녹음 창 왼쪽 위")
        let after = tr("at the top left of the recording panel. Each meeting remembers it.", "아이콘을 눌러 주세요. 회의마다 따로 기억해요.")
        var words = Text(verbatim: before + " " + after)
        if let icon = Self.icon {
            let picture = Text(Image(nsImage: icon))
            words = Text("\(Text(verbatim: before)) \(picture) \(Text(verbatim: after))")
        }
        return IntroColumn(title: tr("Turn on", "켜기"), note: before + " " + after, words: words)
    }

    /// The popover's own icon as an image, because a text can hold nothing else. A template, so it is drawn
    /// in the text's color. Without the empty edge over and under the lines it stands on the baseline by itself;
    /// moved down there, it made the lines of text taller than those beside them.
    private static let icon: NSImage? = {
        let renderer = ImageRenderer(content: LinesInText())
        renderer.scale = 3
        let image = renderer.nsImage
        image?.size = NSSize(width: 14, height: 10.5)
        image?.isTemplate = true
        return image
    }()
}

/// The lines icon without the empty edge over and under it.
private struct LinesInText: View {
    var body: some View { LinesIcon(filled: false).frame(height: 12) }
}

/// Where the call and the captions are on a stage.
@MainActor
private struct LivePlace {
    /// The menu bar and the panel at its smallest, with 8 pt over and under it.
    static let lowest: CGFloat = 208
    /// A screen for the drawer to lie on, large enough for all of it.
    static let drawer = DrawerGeometry(screen: CGRect(x: 0, y: 0, width: 400, height: 400), menuBar: 0,
                                       place: DrawerPlace(side: .right, height: 0.5))

    let stage: CGSize

    /// The panel's own size, or as much of it as fits under the menu bar.
    var scale: CGFloat {
        let tall = (stage.height - IntroMenuBar.height - 16) / DrawerGeometry.panel.height
        return max(0.7, min(1, tall))
    }

    /// The top left of what the drawer is drawn in, which has room around the panel for its shadow.
    var drawerOrigin: CGPoint {
        let panel = Self.drawer.inCanvas(Self.drawer.openPanel)
        let left = stage.width - (8 + panel.width) * scale
        let top = (stage.height + IntroMenuBar.height - panel.height * scale) / 2
        return CGPoint(x: (left - panel.minX * scale).rounded(), y: (top - panel.minY * scale).rounded())
    }

    /// The call's window. It goes on below the stage.
    var window: CGRect {
        let top = IntroMenuBar.height + (stage.height < 300 ? 14 : 22)
        return CGRect(x: 28, y: top, width: max(0, stage.width - 56), height: max(0, stage.height + 14 - top))
    }

    /// One of the four people, in the part of the window that the captions leave free.
    var face: CGSize {
        let width = window.width - 330 * scale - 24 - 10
        let height = window.height - IntroWindow<EmptyView>.bar - 26 - 10
        return CGSize(width: max(0, width / 2), height: max(0, height / 2))
    }
}

private struct IntroLivePicture: View {
    let place: LivePlace

    var body: some View {
        let team = Someone.team
        let canvas = LivePlace.drawer.canvas.size
        IntroWindow(size: place.window.size) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    face(team[1])
                    face(team[2])
                }
                HStack(spacing: 10) {
                    face(team[3])
                    face(Someone.me)
                }
            }
            .padding(.leading, 12)
        }
        .offset(x: place.window.minX, y: place.window.minY)
        IntroMenuBar(time: "10:12")
        Drawer(LivePlace.drawer, state: Self.open) { IntroCaptions() }
            .scaled(place.scale, from: canvas)
            .offset(x: place.drawerOrigin.x, y: place.drawerOrigin.y)
    }

    private static let open: DrawerState = {
        var state = DrawerState(stage: .open)
        state.hasPanel = true
        state.showsPanel = true
        return state
    }()

    private func face(_ person: Someone) -> some View {
        IntroFace(person: person, size: min(52, place.face.height * 0.42).rounded())
            .frame(width: place.face.width, height: place.face.height)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomLeading) {
                Text(person.name)
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 10)
                    .padding(.bottom, 8)
            }
    }
}

/// What is in the captions' panel, set as `LiveTextView` sets it.
private struct IntroCaptions: View {
    private struct Line: Identifiable {
        let id: Int
        let speaker: Someone
        let text: String
        /// The newest is the strongest, my own the lightest.
        let strength: Double
    }

    /// How far down from the top the text fades.
    private static let fade: CGFloat = 26

    private var lines: [Line] {
        let team = Someone.team
        return [
            Line(id: 0, speaker: Someone.me, text: tr("So onboarding is done this week, right?", "그럼 온보딩은 이번 주에 끝나는 거죠?"), strength: 0.45),
            Line(id: 1, speaker: team[1], text: tr("Yes, we finish by Friday and open it to the first customer on Monday.",
                                                   "네, 금요일까지 마무리하고 월요일에 첫 고객에게 열 계획이에요."), strength: 0.68),
            Line(id: 2, speaker: team[3], text: tr("Legal hasn’t finished with the pricing page.", "가격 페이지는 법무 검토가 아직 안 끝났어요."), strength: 0.68),
            Line(id: 3, speaker: team[1], text: tr("Then we add it later.", "그럼 그건 나중에 붙일게요."), strength: 0.95),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.speaker.name)
                        .font(.system(size: 11, weight: .medium))
                        .opacity(0.55)
                        .frame(height: 14)
                    Text(line.text)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .padding(.vertical, 2)
                        .opacity(line.strength)
                }
            }
        }
        .foregroundStyle(Palette.text)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: DrawerGeometry.panel.height - 26, alignment: .bottom)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                Color.black
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }
}
