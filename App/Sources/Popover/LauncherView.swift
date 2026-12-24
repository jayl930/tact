import DesignSystem
import SwiftUI
import TactCore

/// How far the popover is from waiting to recording. Record goes one step at a time towards
/// `recording` and Stop the same way back, each step when the one before has ended, so a fade and a
/// fold never overlap. With Reduce Motion nothing folds, and Stop goes back in one step.
enum RecordPhase: Comparable {
    /// The tiles, the arrows and the Record button.
    case ready
    /// The tiles and arrows have faded. The box is still the button's size.
    case cleared
    /// The box has grown into the recorder.
    case recording
}

/// The popover: one meeting at a time, three centred tiles and the Record button.
/// On Record the tiles fold away and the same box grows into the recorder.
struct LauncherView: View {
    @Environment(PopoverModel.self) private var model
    @Environment(RecorderController.self) private var recorder
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(PresentationMode.self) private var presentation
    @Environment(RecordingAccess.self) private var access
    @Environment(\.appActions) private var actions
    @Environment(\.reducesMotion) private var reduced
    @State private var hoveringRecord = false
    @State private var hoveringTiming = false
    @State private var phase = RecordPhase.ready
    /// What was recorded, kept while the recorder folds away after Stop.
    @State private var recorded: LaunchDraft?
    /// The recording just saved, shown under Record. Kept when the next recording starts (which
    /// clears the recorder's) until the tiles fold away, so it goes in the same motion.
    @State private var saved: UUID?
    /// The mic-silent warning, set inside the fold so the popover's height follows smoothly.
    @State private var silent = false

    private var recording: Bool { recorder.isRecording }
    /// The tiles and arrows are out of sight.
    private var faded: Bool { phase != .ready }
    /// The box is the recorder.
    private var folded: Bool { phase == .recording }

    var body: some View {
        // Until the models are installed there is nothing to record with: the popover only says so.
        if !model.isSetUp && !recording && !folded {
            VStack(spacing: 14) {
                SetupCard()
                bottomRow
            }
        } else {
            launcher
        }
    }

    private var launcher: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            meetingSlide
                .allowsHitTesting(!recording)
            if model.pickerShown && !folded {
                @Bindable var model = model
                PeoplePicker(ids: $model.attendeeIDs) { withAnimation(Motion.fold) { model.pickerShown = false } }
                    .padding(.top, -4)
                    .opacity(faded ? 0 : 1)
                    // Fades in as the tiles slide down off it, and out as they slide back up over it:
                    // nothing leaves a gap for a moment.
                    .transition(Motion.reveal)
            }
            // Above the people picker, so when it closes they slide up over it as it fades.
            if !folded {
                tiles
                    .opacity(faded ? 0 : 1)
                    .transition(Motion.reveal)
                    .zIndex(1)
            }
            control
                .zIndex(1)
            if model.asksForMicrophone, !folded {
                MicrophoneAsk()
                    .padding(.top, -4)
                    .transition(Motion.reveal)
            } else if asksForSystemAudio, !folded {
                SystemAudioAsk()
                    .padding(.top, -4)
                    .opacity(faded ? 0 : 1)
                    .transition(Motion.reveal)
            }
            // Comes and goes with the tiles, so the popover changes height once, as the recorder folds.
            if !folded, !model.asksForMicrophone, let id = saved, let saved = library.recording(id) {
                SavedRow(recording: saved)
                    .background(Palette.background)
                    .padding(.top, -4)
                    .opacity(faded ? 0 : 1)
                    .zIndex(1)
                    .transition(Motion.reveal)
            }
            // Below the recorder, not inside it: the box keeps its size and the panel grows instead.
            // Not tied to `recording`, which turns false at once: it leaves with the fold instead.
            if folded, silent {
                Text(tr("No sound from the mic. Is it muted, or the lid closed?", "마이크 소리가 없어요. 음소거나 덮개를 확인해 주세요."))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.warning)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, -6)
                    .transition(Motion.reveal)
            }
            if let note, !folded {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, -6)
                    .transition(Motion.reveal)
            }
            bottomRow
                .zIndex(1)
        }
        .onAppear {
            saved = recorder.lastSaved
            silent = recorder.micSilent && recording
            recorded = recorder.active
            phase = recording ? .recording : .ready
        }
        .onChange(of: recording) { _, now in follow(now) }
        .onChange(of: recorder.lastSaved) { _, id in
            if let id {
                withAnimation(Motion.fold) { saved = id }
            }
        }
        .onChange(of: recorder.micSilent && recording) { _, now in
            withAnimation(Motion.fold) { silent = now }
        }
        .animation(Motion.fold, value: model.asksForMicrophone)
        .animation(Motion.fold, value: asksForSystemAudio)
    }

    /// The meeting being recorded, or the one Record would start.
    private var shown: LaunchDraft {
        recorder.active ?? (faded ? recorded : nil) ?? model.draft
    }

    /// The meeting about to be recorded needs what the Mac plays, and macOS hasn't allowed that.
    private var asksForSystemAudio: Bool {
        shown.mode.capturesSystemAudio && access.systemAudio != .allowed
    }

    /// Under the Record button: why it didn't work.
    private var note: String? {
        recorder.lastError.map { ErrorText.show($0) }
    }

    private func follow(_ now: Bool) {
        if now {
            recorded = recorder.active
            // The button turns into the recorder under a still pointer, which reports no exit.
            hoveringRecord = false
            withAnimation(Motion.swap) { phase = max(phase, .cleared) } completion: {
                // Stopped since, and perhaps started again: the change that came after takes each step.
                guard recorder.isRecording, phase != .ready else {
                    return
                }
                withAnimation(Motion.fold) {
                    phase = .recording
                    saved = nil
                }
            }
        } else if Motion.fold == nil {
            // With Reduce Motion nothing folds, so there is no step to wait out: the recorder is gone
            // at once and the tiles fade back in the same change. Waiting for the first step to report
            // its end waited for what fades in by itself in it (`reveal`): a quarter of a second with
            // an empty button and no tiles.
            withAnimation(Motion.swap) {
                phase = .ready
                silent = false
            }
        } else {
            withAnimation(Motion.fold) {
                phase = min(phase, .cleared)
                silent = false
            } completion: {
                // Started since, and perhaps stopped again: the same.
                guard !recorder.isRecording, phase != .recording else {
                    return
                }
                // Coming in, so it starts quick and settles, like every other entrance.
                withAnimation(Motion.swap) { phase = .ready }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            // Outside the parts that fade, so it can be switched during a recording too.
            PresentationToggle(isOn: presentation.isOn) { presentation.toggle() }
            Group {
                if folded {
                    Text(recorder.isPaused ? tr("Paused", "일시정지") : tr("Recording", "녹음 중"))
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.text)
                        // Cross-fades with the pause button, instead of cutting while that eases.
                        .contentTransition(.opacity)
                        .animation(Motion.swap, value: recorder.isPaused)
                } else {
                    Text(tr("\(model.index + 1) of \(model.count)", "\(model.index + 1) / \(model.count)"))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
            }
            .font(.system(size: 11))
            // Hidden between the two steps, so "1 of 2" and "Recording" never sit on top of each other.
            .opacity(phase == .cleared || (alone && !folded) ? 0 : 1)
            // With Reduce Motion Stop has no step between, so the word changes at once instead.
            .transaction(value: folded) { transaction in
                if reduced {
                    transaction.animation = nil
                }
            }
            Spacer()
            HStack(spacing: 4) {
                IconButton(systemImage: "chevron.left", label: tr("Previous meeting", "이전 회의")) { model.move(by: -1) }
                IconButton(systemImage: "chevron.right", label: tr("Next meeting", "다음 회의")) { model.move(by: 1) }
                    .padding(.trailing, 6)
                IconButton(systemImage: "plus", label: tr("New meeting", "새 회의")) { model.goToNew() }
            }
            .opacity(faded || alone ? 0 : 1)
            .allowsHitTesting(!recording && !alone)
            .accessibilityHidden(alone)
        }
        .padding(.bottom, -6)
    }

    /// No saved meetings: "New meeting" is all there is, so there is nothing to step through.
    private var alone: Bool { model.count == 1 }

    private var meetingSlide: some View {
        let shown = shown
        let locked = faded || recording
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 6) {
            if model.isNew {
                // The same field before and during recording, so nothing swaps when Record is pressed.
                TitleField(
                    text: locked ? .constant(shown.title) : $model.newTitle,
                    placeholder: tr("New meeting", "새 회의"),
                    label: tr("Meeting name", "회의 이름"),
                    editable: !locked
                )
                .frame(height: 24)
                .help(tr("Name this meeting, or leave it empty for one like \"11 Dec morning meeting\".",
                         "회의 이름을 입력해 주세요. 비워 두면 \"12월 11일 오전 회의\"처럼 저장돼요."))
            } else {
                Text(shown.title)
                    .font(.system(size: 19, weight: .semibold))
                    .kerning(-0.3)
                    .lineLimit(1)
                    .frame(height: 24)
            }
            // The same small button for a saved meeting: people join and leave recurring meetings.
            Button { withAnimation(Motion.fold) { model.pickerShown.toggle() } } label: {
                peopleRow(shown.attendeeIDs, empty: tr("Add people", "사람 추가"))
            }
            .buttonStyle(.plain)
            .help(model.isNew ? "" : tr("Change who is in this meeting. The meeting keeps the change.",
                                        "이 회의의 참석자를 바꿔요. 바꾼 내용은 회의에 저장돼요."))
            .accessibilityHint(tr("Choose who is in this meeting", "회의에 참석하는 사람을 선택해요"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(model.meeting?.id)
        .modifier(MeetingSlideMotion(direction: model.direction))
    }

    /// Avatars (or a dashed "+" when nobody is chosen) and a short count, on one 24 pt line
    /// that starts flush with the title.
    private func peopleRow(_ ids: [UUID], empty: String) -> some View {
        HStack(spacing: 8) {
            if ids.isEmpty {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            } else {
                PeopleAvatars(ids: ids)
            }
            Text(peopleLabel(ids.count, empty: empty))
                .font(.system(size: 12))
        }
        .foregroundStyle(Palette.secondary)
        .frame(height: 24)
        .contentShape(Rectangle())
    }

    private func peopleLabel(_ count: Int, empty: String) -> String {
        switch count {
        case 0: empty
        default: AppLanguage.people(count)
        }
    }

    private var tiles: some View {
        let draft = recorder.active ?? model.draft
        return HStack(spacing: 6) {
            Tile(kind: .mode, label: tr("Mode", "방식"), value: draft.mode.title(.current),
                 position: model.modes.firstIndex(of: draft.mode) ?? 0, count: model.modes.count)
            Tile(kind: .language, label: tr("Language", "언어"), value: Languages.shown(draft.language),
                 position: model.languages.firstIndex(of: draft.language) ?? 0, count: model.languages.count)
            let folder = library.folder(draft.folderID)
            Tile(kind: .folder, label: tr("Save to", "저장 위치"), value: folder?.name ?? SavePlace.tactName,
                 position: model.places.firstIndex(of: SavePlace(folder)) ?? 0, count: model.places.count)
        }
    }

    /// The Record button that becomes the recorder: the same box, filled and taller.
    private var control: some View {
        GrowingBox(grown: folded, hovering: hoveringRecord, backing: Palette.background) {
            Button { model.toggleRecording() } label: {
                // The wave alone: the tooltip and the recorder it turns into say what it does.
                MiniWave(scale: 1.25)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressableRow)
            // In the people picker Return picks the person found.
            .keyboardShortcut(model.pickerShown ? nil : KeyboardShortcut(.return, modifiers: []))
            .disabled(recording)
            // None while a card or a note sits right under the button: the tooltip would cover it.
            .help(model.asksForMicrophone || note != nil ? "" : tr("Start recording  ⌥⇧R", "녹음 시작  ⌥⇧R"))
            .accessibilityLabel(tr("Start recording", "녹음 시작"))
            .tracksHover($hoveringRecord)
            .opacity(faded ? 0 : 1)
            RecorderRow()
                .padding(.horizontal, 14)
                .opacity(folded ? 1 : 0)
                .allowsHitTesting(recording)
        }
    }

    /// Open Tact on the left, when transcription starts in the middle (click for the next option),
    /// Quit on the right.
    private var bottomRow: some View {
        let all = TranscriptionTiming.allCases
        let position = all.firstIndex(of: settings.timing) ?? 0
        return HStack {
            HoverIconButton(systemImage: "square.grid.2x2", size: 15, label: tr("Open Tact", "Tact 열기")) { actions.openWindow() }
                // The window leads on to the update, in Settings.
                .overlay(alignment: .topTrailing) { UpdateDot().padding(4) }
            Spacer()
            Button {
                withAnimation(Motion.cycle) {
                    settings.timing = all[(position + 1) % all.count]
                }
            } label: {
                SlidingText(settings.timing.title, alignment: .center)
                    .frame(width: 110)
                    .font(.system(size: 12))
                    // Only the colour follows the pointer: an animated hover also slid the word.
                    .animation(Motion.hovering(hoveringTiming)) { $0.foregroundStyle(hoveringTiming ? Palette.text : Palette.secondary) }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringTiming = $0 }
            // Nothing to transcribe with yet.
            .opacity(model.isSetUp ? 1 : 0)
            .allowsHitTesting(model.isSetUp)
            .help(tr("When transcription starts. Click to change.", "텍스트 변환 시점 (클릭해서 변경)"))
            .accessibilityLabel(tr("Transcribe", "텍스트 변환") + ": " + settings.timing.title)
            .accessibilityHint(tr("Click for the next option", "눌러서 다음 항목으로 변경"))
            Spacer()
            HoverIconButton(systemImage: "power", size: 14, label: tr("Quit Tact", "Tact 종료")) { actions.quit() }
        }
        .frame(height: 30)
        // Down through the popover's bottom padding too, so the closing picker never shows below it.
        .background { Palette.background.padding(.bottom, -16) }
        .padding(.top, -2)
    }
}

/// The screen icon at the top left of the popover: quiet when off, filled when on.
struct PresentationToggle: View {
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.reducesMotion) private var reduced

    var body: some View {
        // Named while on, and under the pointer: the icon alone didn't say what it does.
        let named = isOn || hovering
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "display")
                    .font(.system(size: 11, weight: .medium))
                if named {
                    Text(tr("Presentation", "발표 모드"))
                        .font(.system(size: 11, weight: .medium))
                        .fixedSize()
                        .transition(Motion.reveal)
                }
            }
            .foregroundStyle(isOn ? Palette.background : Palette.text)
            .padding(.horizontal, named ? 7 : 0)
            .frame(minWidth: 24, minHeight: 24)
            .background(isOn ? Palette.on : (hovering ? Palette.rowHover : .clear), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            // With Reduce Motion the button does not widen: it has room for its name at once, and
            // the name fades in on its own.
            .transaction(value: named) { transaction in
                if reduced {
                    transaction.animation = nil
                }
            }
        }
        .buttonStyle(.pressableIcon)
        .opacity(named ? 1 : 0.75)
        .animation(Motion.swap, value: isOn)
        .tracksHover($hovering)
        .help(isOn
            ? tr("Presentation Mode is on. The menu bar hides while you record. To stop, move the pointer to the top of the screen or press ⌥⇧R.",
                 "발표 모드가 켜져 있어요. 녹음하는 동안 메뉴 막대를 숨겨요. 정지하려면 화면 맨 위로 포인터를 옮기거나 ⌥⇧R을 눌러 주세요.")
            : tr("Presentation Mode: hide the menu bar while you record", "발표 모드: 녹음하는 동안 메뉴 막대 숨기기"))
        .accessibilityLabel(tr("Presentation Mode", "발표 모드"))
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}

/// Small borderless icon button, slightly faded until hovered.
struct HoverIconButton: View {
    let systemImage: String
    let size: CGFloat
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .regular))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(hovering ? 1 : 0.75)
        .tracksHover($hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A tile that steps to the next value in a short list on click, wrapping around.
struct Tile: View {
    @Environment(PopoverModel.self) private var model
    @Environment(\.appActions) private var actions
    let kind: PopoverModel.TileKind
    let label: String
    let value: String
    let position: Int
    let count: Int

    var body: some View {
        let changed = model.isChangedForNow(kind)
        TileFace(label: label, value: value, icon: kind.icon,
                 position: position, count: count, direction: model.direction, changed: changed,
                 hint: changed ? hint + "\n" + tr("For this recording only. The meeting keeps its own.",
                                                  "이번 녹음만 바뀌어요. 회의 설정은 그대로예요.") : hint) {
            if count > 1 {
                model.step(kind)
            } else if kind == .folder {
                actions.addFolder()
            }
        }
        .accessibilityHint(count > 1 ? tr("Click for the next option", "눌러서 다음 항목으로 변경") : tr("Add folder", "폴더 추가"))
        .accessibilityAdjustableAction { direction in
            model.cycle(kind, by: direction == .increment ? 1 : -1)
        }
    }

    private var hint: String {
        switch kind {
        case .mode: tr("Click for the next mode", "눌러서 다음 방식으로 변경")
        case .language: tr("Click for the next language", "눌러서 다음 언어로 변경")
        // A long folder name is cut off in the tile.
        case .folder: value + (count > 1 ? tr(" · Click for the next place", " · 눌러서 다음 위치로 변경")
                                   : tr(" · Click to add a folder", " · 눌러서 폴더 추가"))
        }
    }
}

/// The look of a tile, centred: a small icon instead of a label, a value that slides in from the right
/// when it changes, and position dots. The label is read out by VoiceOver and shown in the tooltip.
struct TileFace: View {
    let label: String
    let value: String
    var icon: String?
    let position: Int
    let count: Int
    /// Which way a new value slides in: +1 from the right, −1 from the left (after ← changed the meeting).
    var direction = 1
    /// Changed for this recording only, on a saved meeting: a small dot after the icon.
    var changed = false
    var hint = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                        .frame(height: 13)
                        .overlay(alignment: .trailing) {
                            Circle()
                                .fill(Palette.text)
                                .frame(width: 4, height: 4)
                                .offset(x: 8)
                                .opacity(changed ? 1 : 0)
                                .animation(Motion.hover, value: changed)
                        }
                }
                SlidingText(value, alignment: .center, direction: direction)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.text)
                PositionDots(position: position, count: count, direction: direction)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
            // Opaque, so the people picker doesn't show through as the tiles slide over it.
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(hint.isEmpty ? label : label + "\n" + hint)
        .accessibilityLabel("\(label): \(value)")
    }
}
