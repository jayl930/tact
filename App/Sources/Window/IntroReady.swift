import DesignSystem
import SwiftUI

/// The last card: where Tact is from now on, the shortcut, and the guide.
struct IntroReady: View {
    @Environment(\.introWidth) private var width
    let ready: Bool
    let again: Bool

    private var title: String {
        again ? tr("Tact is in the menu bar", "Tact는 메뉴 막대에 있어요")
            : ready ? tr("Tact is ready", "이제 Tact를 쓸 수 있어요") : tr("Only the setup is left", "이제 준비만 끝나면 돼요")
    }

    private var note: String {
        again ? tr("Start a recording from the menu bar anytime.", "언제든 메뉴 막대에서 녹음을 시작해 보세요.")
            : ready ? tr("Try a quick recording to see how Tact works.", "짧게 한 번 녹음해 보면 작동 방식을 바로 확인할 수 있어요.")
            : tr("You can start as soon as it’s done.", "끝나는 대로 바로 시작할 수 있어요.")
    }

    var body: some View {
        IntroPage(title: title, note: note) {
            IntroStage { IntroReadyPicture(place: ReadyPlace(stage: $0)) }
                .frame(minHeight: ReadyPlace.lowest, maxHeight: .infinity)
            beside {
                item("mic", tr("Start and stop recording", "녹음 시작과 정지"),
                     tr("Works in any app, without opening Tact.", "어느 앱에서나 Tact를 열지 않고 쓸 수 있어요.")) {
                    Text(verbatim: "⌥⇧R")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                        .frame(height: Metrics.control)
                }
                item("doc.text", tr("Guide", "가이드"),
                     tr("Find everything you just saw—and more—in the online guide.",
                        "방금 본 내용과 자세한 사용법은\(sideBySide ? "\n" : " ")웹사이트 가이드에서 볼 수 있어요.")) {
                    ActionButton(tr("Open the guide", "가이드 보기"), action: Guide.open)
                }
            }
            .padding(.top, 20)
        }
    }

    /// Side by side, or one under the other in a narrow window.
    private var sideBySide: Bool { width >= 680 }

    private var beside: AnyLayout {
        sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 40)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
    }

    private func item(_ icon: String, _ title: String, _ note: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .frame(width: 20, height: 18)
                .accessibilityHidden(true)
            IntroText(title: title, note: note)
            control()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Where the parts of the last picture are on a stage.
@MainActor
private struct ReadyPlace {
    /// Room for the popover at its smallest.
    static let lowest: CGFloat = 256

    let stage: CGSize
    /// The line from the icon to the words.
    let line: CGFloat = 58

    /// The popover's top edge, under that line.
    var top: CGFloat { stage.height >= 392 ? 84 : 70 }

    var scale: CGFloat {
        let tall = (stage.height - top - 14) / IntroPopover.size.height
        return max(0.6, min(1, tall))
    }

    var popover: CGPoint { CGPoint(x: stage.width - 40 - IntroPopover.size.width * scale, y: top) }

    /// The middle of Tact's icon.
    var icon: CGFloat { stage.width - IntroMenuBar.icon }

    /// Where the line ends: past the popover's left edge, so the words are beside it.
    var lineEnd: CGFloat { (min(icon - min(250, stage.width * 0.28), popover.x - 10)).rounded() }

    var path: Path {
        var path = Path()
        path.addLines([
            CGPoint(x: icon, y: IntroMenuBar.height), CGPoint(x: icon, y: line), CGPoint(x: lineEnd, y: line),
        ])
        return path
    }

    /// Another app's window, left of the popover. It goes on below the stage.
    var window: CGRect {
        let under = top + 28
        return CGRect(x: 32, y: under, width: max(0, popover.x - 44 - 32), height: max(0, stage.height + 14 - under))
    }
}

/// Where Tact's icon is, and the popover it opens over whatever is on the screen.
private struct IntroReadyPicture: View {
    let place: ReadyPlace

    /// How long the other app's lines are; the first is its title, and 0 is a gap.
    private static let lines: [CGFloat] = [0.38, 0.82, 0.74, 0.79, 0.46, 0, 0.8, 0.7, 0.76, 0.58]

    var body: some View {
        IntroWindow(size: place.window.size) {
            VStack(alignment: .leading, spacing: 13) {
                ForEach(Self.lines.indices, id: \.self) { line in
                    IntroGrayLine(width: (place.window.width - 60) * Self.lines[line], height: line == 0 ? 12 : 7)
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, Space.standard)
        }
        .offset(x: place.window.minX, y: place.window.minY)
        .accessibilityHidden(true)
        IntroMenuBar(time: "10:00", shows: true).accessibilityHidden(true)
        IntroPopover()
            .scaled(place.scale, from: IntroPopover.size)
            .offset(x: place.popover.x, y: place.popover.y)
        IntroLines(path: place.path)
        words
    }

    private var words: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(tr("Tact is always up here", "Tact는 항상 여기 있어요"))
                .font(.system(size: 16, weight: .semibold))
                .kerning(-0.2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(tr("Closing this window doesn’t quit it.", "이 창을 닫아도 꺼지지 않아요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.trailing)
        .frame(width: max(0, place.lineEnd - 10 - 16), alignment: .trailing)
        // The line meets the middle of the first of them.
        .offset(x: 16, y: place.line - 10)
        .accessibilityElement(children: .combine)
    }
}
