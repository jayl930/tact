import DesignSystem
import SwiftUI
import TactCore

/// What the card of a meeting is doing, which is what decides its height.
enum CardShape: Equatable {
    /// Name, people and the three settings.
    case settings
    /// The people picker is in the settings' place.
    case picking
    /// Name and people, and where it is saved, over the recorder.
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
    /// The settings are out of sight, for a recording.
    var faded = false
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

    /// The people, and at the other end Done while they are picked, or where a running recording is saved.
    private var peopleLine: some View {
        HStack(spacing: 8) {
            Button { model.togglePicker() } label: { people }
                .buttonStyle(.plain)
                .help(meeting == nil ? "" : tr("Edit attendees for this meeting. Changes are saved to the meeting.",
                                               "참여자를 변경하면 이 회의 설정에도 저장돼요."))
                .accessibilityHint(tr("Choose meeting attendees", "회의 참여자 선택"))
                .modifier(MeetingSteps())
                // A long folder name gives way to them.
                .layoutPriority(1)
            // On each other, so one fades out where it is while the other comes.
            ZStack(alignment: .trailing) {
                if shape == .picking {
                    DoneButton { model.closePicker() }
                        .transition(Motion.trade)
                } else if shape == .folded, isRecorded {
                    FolderChip(setting: folder)
                        .transition(Motion.trade)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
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
            SettingButton(setting: CardSetting(kind: .mode, meeting: meeting, label: tr("Mode", "방식"),
                                               value: draft.mode.title(.current), count: model.modes.count))
            SettingButton(setting: CardSetting(kind: .language, meeting: meeting, label: tr("Language", "언어"),
                                               value: Languages.shown(draft.language), count: model.languages.count))
            SettingButton(setting: folder)
        }
        .opacity(away ? 0 : 1)
        // Out before the picker comes, and back in only once it is nearly gone.
        .animation(shape == .picking ? Motion.swap : Motion.tradeIn, value: shape == .picking)
        .allowsHitTesting(!away)
        .accessibilityHidden(away)
    }

    private var folder: CardSetting {
        CardSetting(kind: .folder, meeting: meeting, label: tr("Save to", "저장 위치"),
                    value: library.folder(draft.folderID)?.name ?? SavePlace.tactName, count: model.places.count)
    }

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
