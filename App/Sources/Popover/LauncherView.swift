import DesignSystem
import SwiftUI
import TactCore

/// The popover (final design): one meeting at a time, three centred tiles and the Record button.
/// On Record the tiles fold away and the same box grows into the recorder.
struct LauncherView: View {
    @Environment(PopoverModel.self) private var model
    @Environment(RecorderController.self) private var recorder
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(PresentationMode.self) private var presentation
    @Environment(\.appActions) private var actions
    @State private var hoveringRecord = false
    @State private var hoveringTiming = false
    /// Record runs in two steps: first the tiles and arrows fade (`faded`), then the box grows
    /// into the recorder (`folded`). Stop runs them in reverse. Overlapping them looked messy.
    @State private var faded = false
    @State private var folded = false
    /// The recording's title, kept while the recorder folds away after Stop.
    @State private var recordedTitle = ""

    private var recording: Bool { recorder.isRecording }
    /// Matches the panel's own resize in StatusItemController.fit(height:).
    private static let fold = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.35)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            meetingSlide
                .allowsHitTesting(!recording)
            if model.pickerShown && model.isNew && !folded {
                @Bindable var model = model
                PeoplePicker(ids: $model.newAttendees) { model.pickerShown = false }
                    .padding(.top, -4)
            }
            if !folded {
                tiles
                    .opacity(faded ? 0 : 1)
                    .transition(.opacity)
            }
            if model.isSetUp || recording || folded {
                control
            } else {
                setupPrompt
            }
            if model.isSetUp && !model.hasFolder && !folded {
                Text(tr("Add a folder first. Click Save to.", "저장할 폴더를 먼저 추가해 주세요."))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, -6)
            }
            bottomRow
        }
        .onAppear {
            recordedTitle = recorder.active?.title ?? tr("Meeting", "회의")
            faded = recording
            folded = recording
        }
        .onChange(of: recording) { _, now in follow(now) }
    }

    private func follow(_ now: Bool) {
        if now {
            recordedTitle = recorder.active?.title ?? tr("Meeting", "회의")
            withAnimation(.easeOut(duration: 0.15)) { faded = true } completion: {
                guard recorder.isRecording else {
                    return
                }
                withAnimation(Self.fold) { folded = true }
            }
        } else {
            withAnimation(Self.fold) { folded = false } completion: {
                guard !recorder.isRecording else {
                    return
                }
                withAnimation(.easeIn(duration: 0.15)) { faded = false }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            // Outside the parts that fade, so it can be switched during a recording too.
            PresentationToggle(isOn: presentation.isOn) { presentation.toggle() }
            Group {
                if folded {
                    Text(recorder.state == .paused ? tr("Paused", "일시정지") : tr("Recording", "녹음 중"))
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.text)
                } else {
                    Text(tr("\(model.index + 1) of \(model.count)", "\(model.index + 1) / \(model.count)"))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
            }
            .font(.system(size: 11))
            // Hidden between the two steps, so "1 of 2" and "Recording" never sit on top of each other.
            .opacity(faded != folded ? 0 : 1)
            Spacer()
            HStack(spacing: 4) {
                IconButton(systemImage: "chevron.left", label: tr("Previous meeting", "이전 회의")) { withAnimation(.smooth(duration: 0.35)) { model.move(by: -1) } }
                IconButton(systemImage: "chevron.right", label: tr("Next meeting", "다음 회의")) { withAnimation(.smooth(duration: 0.35)) { model.move(by: 1) } }
                    .padding(.trailing, 6)
                IconButton(systemImage: "plus", label: tr("New meeting", "새 회의")) { withAnimation(.smooth(duration: 0.35)) { model.goToNew() } }
            }
            .opacity(faded ? 0 : 1)
            .allowsHitTesting(!recording)
        }
        .padding(.bottom, -6)
    }

    private var meetingSlide: some View {
        let draft = model.draft
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 6) {
            if model.isNew {
                // The same field before and during recording, so nothing swaps when Record is pressed.
                TitleField(
                    text: faded || recording ? .constant(recordedTitle) : $model.newTitle,
                    placeholder: tr("New meeting", "새 회의"),
                    editable: !(faded || recording)
                )
                .frame(height: 24)
                .help(tr("Name this meeting. Leave it empty for \"Meeting\".", "회의 이름을 입력해 주세요. 비워 두면 \"회의\"로 저장돼요."))
                .accessibilityLabel(tr("Meeting name", "회의 이름"))
            } else {
                Text(faded || recording ? recordedTitle : (model.meeting?.name ?? tr("New meeting", "새 회의")))
                    .font(.system(size: 19, weight: .semibold))
                    .kerning(-0.3)
                    .lineLimit(1)
            }
            if model.isNew {
                Button { model.pickerShown.toggle() } label: {
                    peopleRow(draft.attendeeIDs, empty: tr("Add people", "사람 추가"))
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("Choose who is in this meeting", "회의에 참석하는 사람을 선택해요"))
            } else {
                peopleRow(draft.attendeeIDs, empty: tr("Anyone", "전체"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(model.index)
        .transition(.push(from: model.direction > 0 ? .trailing : .leading))
        .clipped()
    }

    /// Avatars (or a dashed "+" when nobody is chosen) and a short count, on one 24 pt line
    /// that starts flush with the title.
    private func peopleRow(_ ids: [UUID], empty: String) -> some View {
        HStack(spacing: 8) {
            if ids.isEmpty {
                if model.isNew {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                }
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
        let draft = model.draft
        return HStack(spacing: 6) {
            Tile(kind: .mode, label: tr("Mode", "방식"), value: draft.mode.title(.current),
                 position: model.modes.firstIndex(of: draft.mode) ?? 0, count: model.modes.count)
            Tile(kind: .language, label: tr("Language", "언어"), value: Languages.name(draft.language),
                 position: model.languages.firstIndex(of: draft.language) ?? 0, count: model.languages.count)
            if let folder = library.folder(draft.folderID) {
                Tile(kind: .folder, label: tr("Save to", "저장 위치"), value: folder.name,
                     position: model.folders.firstIndex { $0.id == folder.id } ?? 0, count: model.folders.count)
            } else {
                TileFace(label: tr("Save to", "저장 위치"), value: tr("Add folder", "폴더 추가"), position: 0, count: 0, muted: true) { actions.addFolder() }
                    .help(tr("Choose a folder in Finder", "Finder에서 폴더 선택"))
            }
        }
    }

    /// "Outline D" Record button that becomes the recorder: same box, filled, taller.
    private var setupPrompt: some View {
        VStack(spacing: 8) {
            PlainButton(tr("Set up Tact", "시작하기")) { actions.openWindow() }
            Text(tr("Download the models before your first recording.", "처음 녹음하기 전에 모델을 다운로드해 주세요."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var control: some View {
        let shape = RoundedRectangle(cornerRadius: folded ? 12 : 20, style: .circular)
        return ZStack {
            shape
                .fill(folded ? Palette.tile : Palette.faint)
                .overlay {
                    shape.strokeBorder(folded ? Color.clear : (hoveringRecord ? Palette.outlineHover : Palette.outline), lineWidth: 1.5)
                }
            Button { model.toggleRecording() } label: {
                HStack(spacing: 8) {
                    MiniWave()
                    Text(tr("Record", "녹음")).font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [])
            .disabled(!model.hasFolder || recording)
            .help(tr("Start recording  ⌥⇧R", "녹음 시작  ⌥⇧R"))
            .accessibilityLabel(tr("Start recording", "녹음 시작"))
            .onHover { hoveringRecord = $0 }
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
            Spacer()
            Button {
                withAnimation(.smooth(duration: 0.35)) {
                    settings.timing = all[(position + 1) % all.count]
                }
            } label: {
                SlidingText(settings.timing.title, alignment: .center)
                    .frame(width: 110)
                    .font(.system(size: 12))
                    .foregroundStyle(hoveringTiming ? Palette.text : Palette.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringTiming = $0 }
            .help(tr("When transcription starts. Click to change.", "텍스트 변환 시점 (클릭해서 변경)"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("Transcribe", "텍스트 변환") + ": " + settings.timing.title)
            .accessibilityHint(tr("Click for the next option", "눌러서 다음 항목으로 변경"))
            Spacer()
            HoverIconButton(systemImage: "power", size: 14, label: tr("Quit Tact", "Tact 종료")) { actions.quit() }
        }
        .frame(height: 30)
        .padding(.top, -2)
    }
}

/// The screen icon at the top left of the popover: quiet when off, filled when on.
struct PresentationToggle: View {
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "display")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isOn ? Palette.background : Palette.text)
                .frame(width: 24, height: 24)
                .background(isOn ? Palette.on : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isOn || hovering ? 1 : 0.75)
        .animation(.easeOut(duration: 0.2), value: isOn)
        .onHover { hovering = $0 }
        .help(isOn
            ? tr("Presentation Mode is on. The menu bar hides while you record.", "발표 모드가 켜져 있어요. 녹음하는 동안 메뉴 막대를 숨겨요.")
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
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The tiles' little dots: which of N options is picked.
struct PositionDots: View {
    let position: Int
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            if count > 1 {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(i == position ? Palette.on : Palette.off)
                        .frame(width: 4, height: 4)
                }
            }
        }
        .frame(height: 4)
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
        TileFace(label: label, value: value, position: position, count: count) {
            guard count > 1 else {
                return
            }
            withAnimation(.smooth(duration: 0.35)) { model.cycle(kind, by: 1) }
        }
        .accessibilityHint(count > 1 ? tr("Click for the next option", "눌러서 다음 항목으로 변경") : "")
        .accessibilityAdjustableAction { direction in
            model.cycle(kind, by: direction == .increment ? 1 : -1)
        }
    }
}

/// The look of a tile, centred: label, a value that slides in from the right when it changes, position dots.
struct TileFace: View {
    let label: String
    let value: String
    let position: Int
    let count: Int
    var muted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.secondary)
                SlidingText(value, alignment: .center)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(muted ? Palette.secondary : Palette.text)
                PositionDots(position: position, count: count)
                    .padding(.top, 3)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(count > 1 ? tr("Click for the next \(label.lowercased())", "눌러서 다음 \(label)") : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }
}

/// One line of text that pushes in from the right when it changes, like the meeting slide.
/// It slides across the whole width it is given (not just the width of the text), and fades out
/// over a few points past each edge instead of being cut off, so it reads as one moving piece.
struct SlidingText: View {
    let text: String
    let alignment: Alignment
    private let fade: CGFloat = 8

    init(_ text: String, alignment: Alignment = .leading) {
        self.text = text
        self.alignment = alignment
    }

    var body: some View {
        ZStack(alignment: alignment) {
            Text(text)
                .lineLimit(1)
                .id(text)
                .transition(.push(from: .trailing))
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
