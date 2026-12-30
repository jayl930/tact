import DesignSystem
import SwiftUI
import TactCore

/// What the card of a meeting is doing, which is what decides its height.
enum CardShape: Equatable {
    /// Name, people and the three settings, which the arrow shows and hides.
    case settings
    /// The people picker is in the settings' place.
    case picking
    /// Name and people alone.
    case folded

    var height: CGFloat {
        switch self {
        case .settings: 134
        case .picking: 318
        case .folded: 72
        }
    }
}

/// One meeting as a card: its name, its people, and the three settings Record would use. "New meeting"
/// is the same card in outline, with a name to type.
struct MeetingFace: View {
    static let width: CGFloat = 268

    @Environment(PopoverModel.self) private var model
    @Environment(Library.self) private var library
    /// nil on the card of a new meeting.
    let meeting: Meeting?
    let draft: LaunchDraft
    let shape: CardShape
    /// The name can't be typed: Record or Stop was just pressed, or another card is shown.
    var locked = false

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 10)
        VStack(alignment: .leading, spacing: 0) {
            name
            peopleLine
            ZStack(alignment: .top) {
                settings
                    .padding(.top, 10)
                if shape == .picking {
                    picker
                        .padding(.top, 8)
                        .transition(Motion.trade)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .frame(width: Self.width, height: shape.height, alignment: .top)
        .background(meeting == nil ? Palette.faint : Palette.tile, in: outline)
        // The card is as tall as it is now, and nothing in it shows below that, over Record.
        .clipShape(outline)
        .overlay {
            if meeting == nil {
                outline.strokeBorder(Palette.outline, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var name: some View {
        if meeting == nil {
            @Bindable var model = model
            // The same field before and during recording, so nothing swaps when Record is pressed.
            TitleField(
                text: locked ? .constant(givenTitle) : $model.typedTitle,
                placeholder: tr("New meeting", "새 회의"),
                label: tr("Meeting name", "회의 이름"),
                editable: !locked,
                // Before a recording Return is Record's.
                endsOnReturn: isRecorded
            )
            // Its line is a little taller than the name's place.
            .frame(height: 24)
            .padding(.vertical, -2)
            .help(tr("Name this meeting, or leave blank to use a default like \"11 Dec morning meeting\".",
                     "회의 이름을 입력해 주세요. 비워 두면 \"12월 11일 오전 회의\" 형식으로 저장돼요."))
        } else {
            Text(draft.title)
                .font(.system(size: 17, weight: .semibold))
                .kerning(-0.2)
                .lineLimit(1)
                .frame(height: 20)
                .modifier(MeetingSteps())
        }
    }

    /// The new meeting's name, empty while it only has the usual one.
    private var givenTitle: String { AppLanguage.isUntitledMeeting(draft.title) ? "" : draft.title }

    private var isRecorded: Bool {
        if case .recording = model.role {
            return true
        }
        return false
    }

    /// The people, and at the other end the arrow, or Done while they are picked.
    private var peopleLine: some View {
        HStack(spacing: 8) {
            Button { model.togglePicker() } label: { people }
                .buttonStyle(.plain)
                .help(meeting == nil ? "" : tr("Edit attendees for this meeting. Changes are saved to the meeting.",
                                               "참여자를 변경하면 이 회의 설정에도 저장돼요."))
                .accessibilityHint(tr("Choose meeting attendees", "회의 참여자 선택"))
                .modifier(MeetingSteps())
            Spacer(minLength: 0)
            // On each other, so one fades out where it is while the other comes.
            ZStack(alignment: .trailing) {
                if shape == .picking {
                    DoneButton { model.closePicker() }
                        .transition(Motion.trade)
                } else {
                    SettingsArrow()
                        .transition(Motion.trade)
                }
            }
        }
        .frame(height: 28)
    }

    /// Avatars (or a dashed "+" when nobody is chosen) and a short count, flush with the name.
    private var people: some View {
        HStack(spacing: 7) {
            if draft.attendeeIDs.isEmpty {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(Palette.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                peopleText
            } else {
                PeopleAvatars(ids: draft.attendeeIDs, ring: meeting == nil ? Palette.background : Palette.tile)
                    // Fades as one picture: on a card at half strength each avatar showed through the next.
                    .compositingGroup()
                peopleText
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.secondary)
        .padding(.trailing, 8)
        .frame(height: 28)
        .contentShape(Rectangle())
    }

    private var peopleText: some View {
        Text(AppLanguage.people(draft.attendeeIDs.count, others: draft.others, nobody: tr("Add people", "사람 추가")))
            .lineLimit(1)
    }

    private var settings: some View {
        let away = shape != .settings
        return HStack(spacing: 6) {
            SettingButton(kind: .mode, meeting: meeting, label: tr("Mode", "방식"), value: draft.mode.title(.current),
                          count: model.modes.count)
            SettingButton(kind: .language, meeting: meeting, label: tr("Language", "언어"), value: Languages.shown(draft.language),
                          count: model.languages.count)
            SettingButton(kind: .folder, meeting: meeting, label: tr("Save to", "저장 위치"), value: place,
                          count: model.places.count)
        }
        .opacity(away ? 0 : 1)
        // Out before the picker comes or the card has folded, and back in only once the picker is nearly gone.
        .animation(away ? Motion.swap : Motion.tradeIn, value: away)
        .allowsHitTesting(!away)
        .accessibilityHidden(away)
    }

    private var place: String { library.folder(draft.folderID)?.name ?? SavePlace.tactName }

    private var picker: some View {
        @Bindable var model = model
        return PeoplePicker(ids: $model.attendeeIDs, others: $model.others, inCard: true,
                            track: meeting == nil ? Palette.tile : Palette.background) {
            model.closePicker()
        }
    }
}

/// The way to the other meetings for VoiceOver, which sees only the card in the middle.
private struct MeetingSteps: ViewModifier {
    @Environment(PopoverModel.self) private var model

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if model.canMove {
                Button(tr("Previous meeting", "이전 회의")) { model.move(by: -1) }
                Button(tr("Next meeting", "다음 회의")) { model.move(by: 1) }
            }
        }
    }
}

extension PopoverModel {
    /// The settings show on every card: before, during and after a recording, until the arrow hides them.
    var showsSettings: Bool { app.settings.showsCardSettings }

    fileprivate func toggleSettings() {
        // The end of a drag over the arrow is no click on it.
        guard !isDragging else {
            return
        }
        withAnimation(Motion.fold) { app.settings.showsCardSettings.toggle() }
    }
}

/// Shows and hides the settings, at the end of the people's line. What it draws ends where the settings do.
private struct SettingsArrow: View {
    private static let side: CGFloat = 28

    @Environment(PopoverModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let isOpen = model.showsSettings
        let label = isOpen ? tr("Hide settings", "설정 접기") : tr("Show settings", "설정 펼치기")
        Button { model.toggleSettings() } label: {
            FoldArrow(isOpen: isOpen)
                .hoverTint(hovering, rest: Palette.secondary, over: Palette.text)
                .frame(width: Self.side, height: Self.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        // No exit is reported when the popover closes under the pointer.
        .onChange(of: model.isOpen) { hovering = false }
        .help(label)
        .accessibilityLabel(label)
        .padding(.trailing, (FoldArrow.size.width - Self.side) / 2)
    }
}

/// A setting on the card, which goes to the next value in a short list on click, round and round: a small
/// icon instead of a label, over a value that slides in when it changes. The label is read out by
/// VoiceOver and shown in the tooltip.
private struct SettingButton: View {
    @Environment(PopoverModel.self) private var model
    @Environment(\.appActions) private var actions
    let kind: PopoverModel.TileKind
    let meeting: Meeting?
    let label: String
    let value: String
    let count: Int
    @State private var hovering = false

    var body: some View {
        // On each other, so the button fades into its dimmed picture where it is, and back.
        ZStack {
            if isFixed {
                SettingFace(icon: kind.icon, value: value, changed: model.isChangedForNow(kind, of: meeting))
                    .opacity(0.4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label): \(value)")
                    .help(tr("Tact records only the mic this time, so the mode can't change until you stop.",
                             "이번 녹음은 마이크만 녹음하고 있어서 정지할 때까지 방식을 바꿀 수 없어요."))
                    .transition(Motion.dissolve)
            } else {
                button
                    .transition(Motion.dissolve)
            }
        }
        .animation(Motion.swap, value: isFixed)
        // The button goes from under a still pointer, which reports no exit.
        .onChange(of: isFixed) { hovering = false }
    }

    private var isFixed: Bool { kind == .mode && model.isModeFixed }

    private var button: some View {
        let changed = model.isChangedForNow(kind, of: meeting)
        let shape = RoundedRectangle(cornerRadius: 8)
        return Button(action: next) {
            SettingFace(icon: kind.icon, value: value, changed: changed, fill: hovering ? Palette.fillHover : Palette.fill)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .reportsHover(to: $hovering)
        .help(tooltip(changed: changed))
        .accessibilityLabel("\(label): \(value)")
        .accessibilityHint(count > 1 ? tr("Click for the next option", "눌러서 다음 항목으로 변경") : tr("Add folder", "폴더 추가"))
        .accessibilityAdjustableAction { direction in
            model.cycle(kind, by: direction == .increment ? 1 : -1)
        }
    }

    private func next() {
        // The end of a drag over the button is no click on it.
        guard !model.isDragging else {
            return
        }
        if count > 1 {
            model.step(kind)
        } else if kind == .folder {
            actions.addFolder()
        }
    }

    private func tooltip(changed: Bool) -> String {
        let always = label + "\n" + hint
        return changed ? always + "\n" + tr("Applies to this recording only. Your meeting defaults won't change.",
                                          "이번 녹음에만 적용돼요. 기본 회의 설정은 바뀌지 않아요.") : always
    }

    private var hint: String {
        switch kind {
        case .mode: tr("Click for the next mode", "눌러서 다음 방식으로 변경")
        case .language: tr("Click for the next language", "눌러서 다음 언어로 변경")
        // A long folder name is cut off on the button.
        case .folder: value + (count > 1 ? tr(" · Click for the next folder", " · 눌러서 다음 위치로 변경")
                                   : tr(" · Click to add a folder", " · 눌러서 폴더 추가"))
        }
    }
}
