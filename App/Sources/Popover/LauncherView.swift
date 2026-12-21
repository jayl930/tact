import DesignSystem
import SwiftUI
import TactCore

/// The popover: one meeting at a time, three centred tiles and the Record button.
/// On Record the tiles fold away and the same box grows into the recorder.
struct LauncherView: View {
    @Environment(PopoverModel.self) private var model
    @Environment(RecorderController.self) private var recorder
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(PresentationMode.self) private var presentation
    @Environment(\.appActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hoveringRecord = false
    @State private var hoveringTiming = false
    /// Record runs in two steps: first the tiles and arrows fade (`faded`), then the box grows
    /// into the recorder (`folded`). Stop runs them in reverse, so the two never overlap.
    @State private var faded = false
    @State private var folded = false
    /// What was recorded, kept while the recorder folds away after Stop.
    @State private var recorded: LaunchDraft?
    /// The recording just saved, shown under Record. Kept when the next recording starts (which
    /// clears the recorder's) until the tiles fold away, so it goes in the same motion.
    @State private var saved: UUID?
    /// The mic-silent warning, set inside the fold so the popover's height follows smoothly.
    @State private var silent = false

    private var recording: Bool { recorder.isRecording }

    /// Fades in as the tiles slide down off it, and out as they slide back up over it: nothing
    /// leaves a gap for a moment.
    static var pickerTransition: AnyTransition { .opacity }
    /// Anything opening or closing in the popover, and the popover's own height with it.
    static let fold = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.35)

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
                PeoplePicker(ids: $model.attendeeIDs) { withAnimation(Self.fold) { model.pickerShown = false } }
                    .padding(.top, -4)
                    .opacity(faded ? 0 : 1)
                    .transition(Self.pickerTransition)
            }
            // Above the people picker, so when it closes they slide up over it as it fades.
            if !folded {
                tiles
                    .opacity(faded ? 0 : 1)
                    .transition(.opacity)
                    .zIndex(1)
            }
            control
                .zIndex(1)
            if model.asksForMicrophone, !folded {
                MicrophoneAsk()
                    .padding(.top, -4)
                    .transition(.opacity)
            }
            // Comes and goes with the tiles, so the popover changes height once, as the recorder folds.
            if !folded, !model.asksForMicrophone, let id = saved, let saved = library.recording(id) {
                SavedRow(recording: saved)
                    .background(Palette.background)
                    .padding(.top, -4)
                    .opacity(faded ? 0 : 1)
                    .zIndex(1)
                    .transition(.opacity)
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
                    .transition(.opacity)
            }
            if let note, !folded {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, -6)
                    .transition(.opacity)
            }
            bottomRow
                .zIndex(1)
        }
        .onAppear {
            saved = recorder.lastSaved
            silent = recorder.micSilent && recording
            recorded = recorder.active
            faded = recording
            folded = recording
        }
        .onChange(of: recording) { _, now in follow(now) }
        .onChange(of: recorder.lastSaved) { _, id in
            if let id {
                withAnimation(Self.fold) { saved = id }
            }
        }
        .onChange(of: recorder.micSilent && recording) { _, now in
            withAnimation(Self.fold) { silent = now }
        }
        .animation(Self.fold, value: model.asksForMicrophone)
    }

    /// The meeting being recorded, or the one Record would start.
    private var shown: LaunchDraft {
        recorder.active ?? (faded ? recorded : nil) ?? model.draft
    }

    /// Under the Record button: why it didn't work, or what it needs first.
    private var note: String? {
        if let error = recorder.lastError {
            return ErrorText.show(error)
        }
        return model.isSetUp && !model.hasFolder ? tr("Add a folder to save to first.", "저장할 폴더를 먼저 추가해 주세요.") : nil
    }

    private func follow(_ now: Bool) {
        if now {
            recorded = recorder.active
            // The button turns into the recorder under a still pointer, which reports no exit.
            hoveringRecord = false
            withAnimation(Motion.swap) { faded = true } completion: {
                guard recorder.isRecording else {
                    return
                }
                withAnimation(Self.fold) {
                    folded = true
                    saved = nil
                }
            }
        } else {
            withAnimation(Self.fold) {
                folded = false
                silent = false
            } completion: {
                guard !recorder.isRecording else {
                    return
                }
                // Coming in, so it starts quick and settles, like every other entrance.
                withAnimation(Motion.swap) { faded = false }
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
            .opacity(faded != folded || (alone && !folded) ? 0 : 1)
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
            Button { withAnimation(Self.fold) { model.pickerShown.toggle() } } label: {
                peopleRow(shown.attendeeIDs, empty: tr("Add people", "사람 추가"))
            }
            .buttonStyle(.plain)
            .help(model.isNew ? "" : tr("Change who is in this meeting. The meeting keeps the change.",
                                        "이 회의의 참석자를 바꿔요. 바꾼 내용은 회의에 저장돼요."))
            .accessibilityHint(tr("Choose who is in this meeting", "회의에 참석하는 사람을 선택해요"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(model.meeting?.id)
        .modifier(MeetingSlideMotion(direction: model.direction, reduced: reduced))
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
            if let folder = library.folder(draft.folderID) {
                Tile(kind: .folder, label: tr("Save to", "저장 위치"), value: folder.name,
                     position: model.folders.firstIndex { $0.id == folder.id } ?? 0, count: model.folders.count)
            } else {
                TileFace(label: tr("Save to", "저장 위치"), value: tr("Add folder", "폴더 추가"), icon: PopoverModel.TileKind.folder.icon,
                         position: 0, count: 0, muted: true,
                         hint: tr("Choose a folder in Finder", "Finder에서 폴더 선택")) { actions.addFolder() }
            }
        }
    }

    /// The Record button that becomes the recorder: the same box, filled and taller.
    private var control: some View {
        let shape = RoundedRectangle(cornerRadius: folded ? 12 : 20, style: .circular)
        return ZStack {
            shape
                .fill(Palette.background)
            shape
                .fill(folded ? Palette.tile : Palette.faint)
                .overlay {
                    shape.strokeBorder(folded ? Color.clear : (hoveringRecord ? Palette.outlineHover : Palette.outline), lineWidth: 1.5)
                }
            Button { model.toggleRecording() } label: {
                // The wave alone: the tooltip and the recorder it turns into say what it does.
                MiniWave(scale: 1.25)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressableRow)
            // In the people picker Return picks the person found.
            .keyboardShortcut(model.pickerShown ? nil : KeyboardShortcut(.return, modifiers: []))
            .disabled(!model.hasFolder || recording)
            // None while a card or a note sits right under the button: the tooltip would cover it.
            .help(model.asksForMicrophone || note != nil ? "" : tr("Start recording  ⌥⇧R", "녹음 시작  ⌥⇧R"))
            .accessibilityLabel(tr("Start recording", "녹음 시작"))
            .onHover { hoveringRecord = $0 }
            .animation(Motion.hovering(hoveringRecord), value: hoveringRecord)
            .opacity(faded ? 0 : 1)
            RecorderRow()
                .padding(.horizontal, 14)
                .opacity(folded ? 1 : 0)
                .allowsHitTesting(recording)
        }
        .frame(height: folded ? 60 : 40)
        .opacity(model.hasFolder || recording || folded ? 1 : 0.4)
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
                        .transition(.opacity)
                }
            }
            .foregroundStyle(isOn ? Palette.background : Palette.text)
            .padding(.horizontal, named ? 7 : 0)
            .frame(minWidth: 24, minHeight: 24)
            .background(isOn ? Palette.on : (hovering ? Palette.rowHover : .clear), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressableIcon)
        .opacity(named ? 1 : 0.75)
        .animation(Motion.swap, value: isOn)
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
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
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A tile that steps to the next value in a short list on click, wrapping around.
struct Tile: View {
    @Environment(PopoverModel.self) private var model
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
            guard count > 1 else {
                return
            }
            model.step(kind)
        }
        .accessibilityHint(count > 1 ? tr("Click for the next option", "눌러서 다음 항목으로 변경") : "")
        .accessibilityAdjustableAction { direction in
            model.cycle(kind, by: direction == .increment ? 1 : -1)
        }
    }

    private var hint: String {
        switch kind {
        case .mode: tr("Click for the next mode", "눌러서 다음 방식으로 변경")
        case .language: tr("Click for the next language", "눌러서 다음 언어로 변경")
        // A long folder name is cut off in the tile.
        case .folder: value + (count > 1 ? tr(" · Click for the next folder", " · 눌러서 다음 폴더로 변경") : "")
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
    var muted = false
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
                    .foregroundStyle(muted ? Palette.secondary : Palette.text)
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

/// One line of text that slides in when it changes, from the right unless `direction` is −1, like the
/// meeting slide. The old value is gone before it nears the tile's edge, and the new one shows only once
/// it is clear of it, so neither is ever seen cut off at the edge or beside the other. With Reduce
/// Motion it only fades.
struct SlidingText: View {
    let text: String
    /// A small symbol before the text that moves with it, like a folder's.
    var icon: String?
    let alignment: Alignment
    let direction: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let fade: CGFloat = 8

    init(_ text: String, icon: String? = nil, alignment: Alignment = .leading, direction: Int = 1) {
        self.text = text
        self.icon = icon
        self.alignment = alignment
        self.direction = direction
    }

    var body: some View {
        ZStack(alignment: alignment) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                }
                Text(text)
                    .lineLimit(1)
            }
            .id(text)
            .transition(reduced ? .opacity : .slideThrough(direction))
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .padding(.horizontal, fade)
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: fade)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: fade)
            }
        }
        .padding(.horizontal, -fade)
    }
}

/// How the meeting's name and people change: the tiles' own short slide with a fast fade, behind soft
/// edges, so the old name is gone before the new one comes and neither is ever cut off at a hard edge.
/// It used to push the whole width inside a hard edge: both names showed at once, cut in half.
private struct MeetingSlideMotion: ViewModifier {
    let direction: Int
    let reduced: Bool
    private let fade: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .transition(reduced ? .opacity : .slideThrough(direction))
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: fade)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: fade)
                }
                .padding(.horizontal, -fade)
            }
    }
}

/// A short slide to the left with a quick fade: out of sight halfway through the move.
private struct SlideThrough: ViewModifier, Animatable {
    /// -1 arriving from the right, 0 in place, 1 gone to the left.
    var phase: CGFloat
    private let distance: CGFloat = 16

    nonisolated var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func body(content: Content) -> some View {
        content
            .offset(x: -phase * distance)
            .opacity(max(0, 1 - abs(phase) * 2))
    }
}

extension AnyTransition {
    /// For `SlidingText`: in from the right and out to the left (or the other way for −1), fading fast
    /// so the two never overlap.
    static func slideThrough(_ direction: Int) -> AnyTransition {
        let way = CGFloat(direction < 0 ? -1 : 1)
        return .asymmetric(
            insertion: .modifier(active: SlideThrough(phase: -way), identity: SlideThrough(phase: 0)),
            removal: .modifier(active: SlideThrough(phase: way), identity: SlideThrough(phase: 0))
        )
    }
}
