import DesignSystem
import SwiftUI
import TactCore

/// What the card of a meeting is doing, which is what decides its height.
enum CardShape: Equatable {
    /// Name, people and the three settings.
    case settings
    /// The people picker is in the settings' place.
    case picking
    /// Name and people only, over the recorder.
    case folded

    var height: CGFloat {
        switch self {
        case .settings: 134
        case .picking: 276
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
    /// The settings and the picker are out of sight, for a recording.
    var faded = false
    /// A recording is on: nothing can be changed.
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
                        .opacity(faded ? 0 : 1)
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
                text: locked ? .constant(draft.title) : $model.newTitle,
                placeholder: tr("New meeting", "새 회의"),
                label: tr("Meeting name", "회의 이름"),
                editable: !locked
            )
            // Its line is a little taller than the name's place.
            .frame(height: 24)
            .padding(.vertical, -2)
            .help(tr("Name this meeting, or leave it empty for one like \"11 Dec morning meeting\".",
                     "회의 이름을 입력해 주세요. 비워 두면 \"12월 11일 오전 회의\"처럼 저장돼요."))
        } else {
            Text(draft.title)
                .font(.system(size: 17, weight: .semibold))
                .kerning(-0.2)
                .lineLimit(1)
                .frame(height: 20)
                .modifier(MeetingSteps())
        }
    }

    /// The people, and Done at the other end while they are picked.
    private var peopleLine: some View {
        HStack(spacing: 8) {
            Button { model.togglePicker() } label: { people }
                .buttonStyle(.plain)
                .help(meeting == nil ? "" : tr("Change who is in this meeting. The meeting keeps the change.",
                                               "이 회의의 참석자를 바꿔요. 바꾼 내용은 회의에 저장돼요."))
                .accessibilityHint(tr("Choose who is in this meeting", "회의에 참석하는 사람을 선택해요"))
                .modifier(MeetingSteps())
            Spacer(minLength: 0)
            if shape == .picking {
                DoneButton { model.closePicker() }
                    .opacity(faded ? 0 : 1)
                    .transition(Motion.trade)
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
                Text(tr("Add people", "사람 추가"))
            } else {
                PeopleAvatars(ids: draft.attendeeIDs, ring: meeting == nil ? Palette.background : Palette.tile)
                    // Fades as one picture: on a card at half strength each avatar showed through the next.
                    .compositingGroup()
                Text(AppLanguage.people(draft.attendeeIDs.count))
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.secondary)
        .padding(.trailing, 8)
        .frame(height: 28)
        .contentShape(Rectangle())
    }

    private var settings: some View {
        let away = faded || shape == .picking
        return HStack(spacing: 6) {
            SettingButton(kind: .mode, meeting: meeting, label: tr("Mode", "방식"), value: draft.mode.title(.current),
                          count: model.modes.count)
            SettingButton(kind: .language, meeting: meeting, label: tr("Language", "언어"), value: Languages.shown(draft.language),
                          count: model.languages.count)
            SettingButton(kind: .folder, meeting: meeting, label: tr("Save to", "저장 위치"), value: place,
                          count: model.places.count)
        }
        .opacity(away ? 0 : 1)
        // Out before the picker comes, and back in only once it is nearly gone.
        .animation(shape == .picking ? Motion.swap : Motion.tradeIn, value: shape == .picking)
        .allowsHitTesting(!away)
        .accessibilityHidden(away)
    }

    private var place: String { library.folder(draft.folderID)?.name ?? SavePlace.tactName }

    private var picker: some View {
        @Bindable var model = model
        return PeoplePicker(ids: $model.attendeeIDs, inCard: true, track: meeting == nil ? Palette.tile : Palette.background) {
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
        let changed = model.isChangedForNow(kind, of: meeting)
        let shape = RoundedRectangle(cornerRadius: 8)
        Button(action: next) {
            face(changed: changed)
                .background(hovering ? Palette.fillHover : Palette.fill, in: shape)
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

    /// Measured on what is drawn: about 10 pt over the icon and under the value. A line of text has room
    /// under its letters, so its box ends nearer to the edge than the icon's.
    private func face(changed: Bool) -> some View {
        VStack(spacing: 1.5) {
            Image(systemName: kind.icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(height: 12)
                // Changed for this recording only.
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(Palette.text)
                        .frame(width: 4, height: 4)
                        .offset(x: 7)
                        .opacity(changed ? 1 : 0)
                        .animation(Motion.hover, value: changed)
                }
            SlidingText(value, alignment: .center)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.text)
                .frame(height: 16)
        }
        .padding(.horizontal, 5)
        .padding(.top, 9.75)
        .frame(maxWidth: .infinity)
        .frame(height: 48, alignment: .top)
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
        return changed ? always + "\n" + tr("For this recording only. The meeting keeps its own.",
                                          "이번 녹음만 바뀌어요. 회의 설정은 그대로예요.") : always
    }

    private var hint: String {
        switch kind {
        case .mode: tr("Click for the next mode", "눌러서 다음 방식으로 변경")
        case .language: tr("Click for the next language", "눌러서 다음 언어로 변경")
        // A long folder name is cut off on the button.
        case .folder: value + (count > 1 ? tr(" · Click for the next place", " · 눌러서 다음 위치로 변경")
                                   : tr(" · Click to add a folder", " · 눌러서 폴더 추가"))
        }
    }
}
