import DesignSystem
import SwiftUI
import TactCore

/// The screen icon at the top left of the popover.
struct PresentationToggle: View {
    @Environment(AppSettings.self) private var settings
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        IconToggle(isOn: isOn, label: tr("Presentation Mode", "발표 모드"), help: help, action: action) { ScreenIcon(filled: $0) }
    }

    private var keys: String { settings.recordShortcut.title }

    private var help: String {
        isOn
            ? tr("Presentation Mode is on. The menu bar hides while recording—move the pointer to the top of the screen or press \(keys) to stop.",
                 "발표 모드가 켜져 있어요. 녹음 중 메뉴 막대를 숨기며, 화면 맨 위로 커서를 옮기거나 \(keys) 키를 눌러 정지할 수 있어요.")
            : tr("Presentation Mode: hide the menu bar while recording", "발표 모드: 녹음 중 메뉴 막대 숨기기")
    }
}

/// The lines of text beside it: live text at the screen's edge.
struct LiveToggle: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        IconToggle(isOn: isOn, label: tr("Live captions", "실시간 자막"), help: help, action: action) { LinesIcon(filled: $0) }
    }

    private var help: String {
        isOn
            ? tr("Live captions are on. Click the tab at the edge of your screen while recording.",
                 "실시간 자막이 켜져 있어요. 녹음 중 화면 가장자리의 탭을 누르면 열려요.")
            : tr("Live captions: view captions at the edge of your screen while recording", "실시간 자막: 녹음 중 화면 가장자리에서 보기")
    }
}

/// A bare icon that is a switch: a faint outline when off, solid when on. Its name is in the tooltip.
private struct IconToggle<Icon: View>: View {
    let isOn: Bool
    let label: String
    let help: String
    let action: () -> Void
    /// Solid, or in outline.
    @ViewBuilder let icon: (Bool) -> Icon
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                icon(false)
                    .opacity(isOn ? 0 : (hovering ? 0.8 : 0.5))
                icon(true)
                    .opacity(isOn ? 1 : 0)
            }
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .animation(Motion.swap, value: isOn)
            .tracksHover($hovering)
        }
        .buttonStyle(.pressableIcon)
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}

/// A screen on its stand, in outline or solid. Drawn, because SF Symbols has no filled one of it, and the
/// two have to lie on each other exactly.
struct ScreenIcon: View {
    let filled: Bool

    var body: some View {
        let screen = RoundedRectangle(cornerRadius: 1.6)
        ZStack(alignment: .top) {
            if filled {
                screen.fill(Palette.text).frame(width: 13.4, height: 9.4)
            } else {
                screen.strokeBorder(Palette.text, lineWidth: 1.35).frame(width: 13.4, height: 9.4)
            }
            // The post and the foot.
            Rectangle().fill(Palette.text).frame(width: 1.35, height: 2).padding(.top, 9)
            Capsule().fill(Palette.text).frame(width: 6.4, height: 1.35).padding(.top, 10.5)
        }
        .frame(width: 16, height: 11.85, alignment: .top)
        .accessibilityHidden(true)
    }
}

/// Three lines of text, the last one shorter, thin or heavy. Drawn, so that both lie on each other exactly.
struct LinesIcon: View {
    let filled: Bool

    var body: some View {
        LinesShape()
            .stroke(Palette.text, style: StrokeStyle(lineWidth: filled ? 2.5 : 1.35, lineCap: .round))
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

/// In a box of 16 pt.
private struct LinesShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for (y, end) in [(4, 13.5), (8, 13.5), (12, 9)] as [(CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: rect.minX + 2.5, y: rect.minY + y))
                path.addLine(to: CGPoint(x: rect.minX + end, y: rect.minY + y))
            }
        }
    }
}

extension PopoverModel {
    /// The meeting the two switches at the top are for: the one the recording under way started as, or the
    /// shown one.
    private var switchedID: Meeting.ID? {
        app.recorder.active == nil ? meeting?.id : app.recorder.startedAs
    }

    var offersLive: Bool { !app.settings.liveTextOff }
    var showsLive: Bool { app.switches.showsLive(in: switchedID) }
    var presentation: Bool { app.switches.presentation(in: switchedID) }

    /// Kept with the meeting, like its people; the recording under way follows at once.
    func toggleLive() {
        app.switches.setShowsLive(!showsLive, in: switchedID)
    }

    func togglePresentation() {
        app.switches.setPresentation(!presentation, in: switchedID)
        if presentation, !app.recorder.isRecording {
            app.presentation.askPermission(for: switchedID)
        }
    }
}
