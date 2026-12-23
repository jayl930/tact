import DesignSystem
import SwiftUI
import TactCore

/// What a new user can't tell from the words alone: how a meeting is recorded, where it is saved and
/// when it is transcribed. A small "?" beside each opens it; Settings › General hides them all.
enum Explanation: Hashable {
    case mode, place, timing

    @MainActor var title: String {
        switch self {
        case .mode: tr("Mode", "방식")
        case .place: tr("Save to", "저장 위치")
        case .timing: tr("Transcribe", "텍스트 변환")
        }
    }

    /// Each choice and what it does, in the order a click goes through them.
    @MainActor var lines: [(name: String, does: String)] {
        switch self {
        case .mode:
            MeetingMode.allCases.map { ($0.title(.current), Self.what($0)) }
        case .place:
            [(SavePlace.tactName, tr("In Tact only, no file", "Tact에만 저장해요")),
             (tr("Folder", "폴더"), tr("Also as a Markdown file", "Markdown 파일로도 저장해요"))]
        case .timing:
            TranscriptionTiming.allCases.map { ($0.title, Self.when($0)) }
        }
    }

    @MainActor private static func what(_ mode: MeetingMode) -> String {
        switch mode {
        case .inPerson: tr("Records on your Mac only", "내 컴퓨터로만 녹음해요")
        case .online: tr("Records Zoom or Meet too", "Zoom, Meet 소리도 녹음해요")
        case .hybrid: tr("Records room and call", "회의실과 온라인 모두 녹음해요")
        }
    }

    @MainActor private static func when(_ timing: TranscriptionTiming) -> String {
        switch timing {
        case .immediately: tr("When you stop recording", "정지하면 바로 변환해요")
        // The whole trip, on two lines: "when you open your Mac" alone didn't say what it is for.
        case .onReturn: tr("Close your Mac and go.\nStarts when you reopen it", "노트북 닫고 이동하세요.\n다시 열면 변환해요")
        case .manual: tr("When you press Transcribe", "직접 누를 때만 변환해요")
        }
    }
}

/// The small "?" itself.
struct ExplanationMark: View {
    let about: Explanation
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: "?")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hovering ? Palette.text : Palette.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        .accessibilityLabel(tr("About \(about.title)", "\(about.title) 설명"))
    }
}

/// What an opened "?" shows: every choice, the current one brighter, and the way to hide them all.
struct ExplanationLines: View {
    @Environment(AppSettings.self) private var settings
    let about: Explanation
    /// The choice in use; nil shows them all alike.
    var current: Int?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                ForEach(Array(about.lines.enumerated()), id: \.offset) { index, line in
                    GridRow {
                        Text(line.name).fontWeight(.medium)
                        Text(line.does)
                            .lineSpacing(2)
                            .foregroundStyle(Palette.secondary)
                            // Breaks only where the words do: in the window's menu the grid wrapped them early.
                            .fixedSize()
                    }
                    .opacity(current == nil || current == index ? 1 : 0.75)
                }
            }
            Hairline().padding(.top, 7).padding(.bottom, 2)
            Button {
                close()
                settings.showsExplanations = false
            } label: {
                Text(tr("Hide ? buttons", "? 버튼 숨기기"))
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Settings › General brings them back", "설정 › 일반에서 다시 켤 수 있어요"))
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.text)
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 4, trailing: 12))
    }
}

/// A "?" in the window, whose explanation hangs from it like a menu.
struct ExplanationButton: View {
    @Environment(AppSettings.self) private var settings
    let about: Explanation
    var current: Int?
    @State private var open = false

    var body: some View {
        if settings.showsExplanations {
            ExplanationMark(about: about) { open = true }
                .tactMenu(isPresented: $open, width: 276) { _ in
                    ExplanationLines(about: about, current: current) { open = false }
                }
        }
    }
}

// MARK: In the popover

/// Where the popover's explained controls are.
private struct ExplainedKey: PreferenceKey {
    static var defaultValue: [Explanation: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [Explanation: Anchor<CGRect>], nextValue: () -> [Explanation: Anchor<CGRect>]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

extension View {
    /// The popover's explanation of `about` opens right above this view. Nil explains nothing.
    func explained(_ about: Explanation?) -> some View {
        anchorPreference(key: ExplainedKey.self, value: .bounds) { place in
            about.map { [$0: place] } ?? [:]
        }
    }

    /// Draws the popover's open explanation, over an area that closes it on a click anywhere else.
    func explanationHost() -> some View {
        modifier(ExplanationHost())
    }
}

private struct ExplanationHost: ViewModifier {
    @Environment(PopoverModel.self) private var model
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ExplainedKey.self, alignment: .topLeading) { places in
            GeometryReader { space in
                ZStack(alignment: .topLeading) {
                    if let about = model.explaining, let place = places[about] {
                        Button(action: close) { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        MenuPanel(width: space.size.width, padded: false, close: close) {
                            ExplanationLines(about: about, current: current(about), close: close)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        // Never over the control it is about. It may reach into the popover's own padding.
                        .frame(height: max(0, space[place].minY - 6), alignment: .bottom)
                        .transition(MenuMotion.transition(anchor: .bottom))
                    }
                }
                .animation(Motion.menuIn, value: model.explaining)
            }
        }
    }

    private func close() {
        model.explaining = nil
    }

    private func current(_ about: Explanation) -> Int? {
        switch about {
        case .mode: MeetingMode.allCases.firstIndex(of: model.draft.mode)
        case .place: model.draft.folderID == nil ? 0 : 1
        case .timing: TranscriptionTiming.allCases.firstIndex(of: settings.timing)
        }
    }
}
