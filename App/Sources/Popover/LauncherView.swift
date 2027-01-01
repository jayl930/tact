import DesignSystem
import SwiftUI
import TactCore

/// How far the popover is from waiting to recording. Record goes one step at a time towards
/// `recording` and Stop the same way back, each step when the one before has ended, so a fade and a
/// fold never overlap. With Reduce Motion nothing folds, and Stop goes back at once.
enum RecordPhase: Comparable {
    /// The + and the Record button.
    case ready
    /// They have faded. The box is still the button's size.
    case cleared
    /// The box has grown into the recorder.
    case recording
}

/// The popover: the card of one meeting, with the edges of the ones beside it, and the Record button.
/// On Record the card stays as it is, and can still be changed, and the button's box grows into the recorder.
struct LauncherView: View {
    @Environment(PopoverModel.self) private var model
    @Environment(RecorderController.self) private var recorder
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(RecordingAccess.self) private var access
    @Environment(\.appActions) private var actions
    @State private var hoveringRecord = false
    @State private var hoveringTiming = false
    @State private var phase = RecordPhase.ready
    /// What was recorded, kept while the recorder folds away after Stop.
    @State private var recorded: LaunchDraft?
    /// The recording last saved, shown under Record. Kept when the next recording starts (which
    /// clears the recorder's) until the card folds, so it goes in the same motion, and when its note is
    /// opened until the popover has closed.
    @State private var saved: UUID?
    /// What is wrong with the sound, set inside the fold so the popover's height follows smoothly.
    @State private var warning: RecordingWarning?

    private var recording: Bool { recorder.isRecording }
    /// The + and the Record button's wave are out of sight.
    private var faded: Bool { phase != .ready }
    /// The box is the recorder.
    private var folded: Bool { phase == .recording }
    /// The popover's own cards are locked from Record until the recorder has folded away again. The
    /// recording's can be changed once the recorder has grown, until Stop.
    private var locked: Bool {
        if let cards = model.recorded {
            return !folded || cards.isLocked
        }
        return faded || recording
    }

    var body: some View {
        // Until the models are installed there is nothing to record with: the popover only says so.
        if !model.isSetUp && !recording && !folded {
            VStack(spacing: 14) {
                SetupCard()
                bottomRow
            }
        } else {
            let question = model.question
            ZStack(alignment: .top) {
                if let question {
                    VStack(spacing: 14) {
                        MeetingQuestion { model.dropQuestion() }
                            // Anew when the recording was changed in the window since: a name that was still being typed
                            // as the popover closed would stay in its field.
                            .id(ObjectIdentifier(question))
                            .environment(question)
                        if let note {
                            Remark(text: note)
                                .transition(Motion.reveal)
                        }
                    }
                    .transition(Motion.dissolve)
                } else {
                    launcher
                        .transition(Motion.dissolve)
                }
            }
            .animation(Motion.fold, value: question == nil)
        }
    }

    private var launcher: some View {
        VStack(alignment: .leading, spacing: 14) {
            topRow
            MeetingStrip(shown: shown, locked: locked)
                // The recording has cards of its own, in the same place.
                .environment(model.recorded ?? model)
            control
                // 12 pt under the card, and 6 pt as the recorder, which goes with the card.
                .padding(.top, folded ? -8 : -2)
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
            // Comes and goes with the +, so the popover changes height once, as the recorder folds.
            // The listed one, which has all the row shows: the whole one is read with its transcript.
            if !folded, !model.asksForMicrophone, let id = saved, let saved = library.recordings.first(where: { $0.id == id }) {
                SavedRow(recording: saved)
                    .background(Palette.background)
                    .padding(.top, -4)
                    .opacity(faded ? 0 : 1)
                    .allowsHitTesting(!faded && !recording)
                    .accessibilityHidden(faded)
                    .zIndex(1)
                    .transition(Motion.reveal)
            }
            // Below the recorder, not inside it: the box keeps its size and the panel grows instead.
            // Not tied to `recording`, which turns false at once: it leaves with the fold instead.
            if folded, let warning {
                Remark(text: warning.text, color: Palette.warning)
                    .transition(Motion.reveal)
            }
            if let note, !folded {
                Remark(text: note)
                    .transition(Motion.reveal)
            }
            bottomRow
                .zIndex(1)
        }
        .onAppear {
            saved = recorder.lastSaved
            warning = recording ? recorder.warning : nil
            recorded = recorder.active
            phase = recording ? .recording : .ready
            // Started with the shortcut while the question was here: the recorder is there at once, with no fold to end.
            if recording {
                model.recorded?.joinRow()
            }
        }
        .onChange(of: recording) { _, now in follow(now) }
        // Kept as it is changed, for the way back after Stop.
        .onChange(of: model.recorded?.draft) { _, draft in
            if let draft {
                recorded = draft
            }
        }
        .onChange(of: recorder.lastSaved) { _, id in
            if let id {
                withAnimation(Motion.fold) { saved = id }
            } else if !model.isOpen {
                dropOpened()
            }
        }
        // Opening the note from here closes the popover, which fades as it is: the row goes once it is gone.
        .onChange(of: model.isOpen) { _, open in
            if !open {
                dropOpened()
            }
        }
        .onChange(of: recording ? recorder.warning : nil) { _, now in
            withAnimation(Motion.fold) { warning = now }
        }
        .animation(Motion.fold, value: model.asksForMicrophone)
        .animation(Motion.fold, value: asksForSystemAudio)
    }

    /// The meeting being recorded, or the one Record would start.
    private var shown: LaunchDraft {
        model.recorded?.draft ?? recorder.active ?? (faded ? recorded : nil) ?? model.draft
    }

    /// The meeting about to be recorded takes what the Mac plays, and macOS hasn't allowed that. Automatic
    /// records without it, but the other side of an online meeting would be missing: it is said before,
    /// not found out after.
    private var asksForSystemAudio: Bool {
        shown.mode.capturesSystemAudio && access.systemAudio != .allowed
    }

    /// Under the Record button, or the question's: why it didn't work, or the recording ended by itself.
    private var note: String? {
        recorder.lastError.map { ErrorText.show($0) }
    }

    /// Takes the row away once its note was opened, out of sight and so without a motion. When a recording
    /// starts instead, it leaves in the fold.
    private func dropOpened() {
        guard recorder.lastSaved == nil, !recorder.isRecording else {
            return
        }
        withAnimation(nil) { saved = nil }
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
                    model.recorded?.pickerShown = false
                } completion: {
                    model.recorded?.joinRow()
                }
            }
        } else if Motion.fold == nil {
            // With Reduce Motion nothing folds, so Stop has no steps to take: everything is in its
            // place at once. Taking the two steps left an empty button for a moment. Not in an animation
            // either: that slid the bottom row as the recorder went.
            withAnimation(nil) {
                phase = .ready
                warning = nil
            }
        } else {
            withAnimation(Motion.fold) {
                phase = min(phase, .cleared)
                warning = nil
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

    /// Presentation Mode and live text at the left, a new meeting at the right: bare icons, the outer two
    /// in the columns of the bottom row's.
    private var topRow: some View {
        HStack(spacing: 4) {
            // Outside the parts that fade, so they can be switched during a recording too.
            PresentationToggle(isOn: model.presentation) { model.togglePresentation() }
            if model.offersLive {
                LiveToggle(isOn: model.showsLive) { model.toggleLive() }
            }
            Spacer()
            // Without a saved meeting the new one is all there is.
            if model.hasMeetings {
                NewMeetingButton(isOpen: model.isNew) { model.toggleNew() }
                    .opacity(faded ? 0 : 1)
                    .allowsHitTesting(!faded && !recording)
                    .accessibilityHidden(faded)
            }
        }
        .frame(height: 28)
        // The bottom row's buttons are 30 wide.
        .padding(.horizontal, 1)
        .padding(.top, -4)
        .padding(.bottom, -6)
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
            .keyboardShortcut(model.frontCards.pickerShown ? nil : KeyboardShortcut(.return, modifiers: []))
            .disabled(recording)
            // None while a card or a note sits right under the button: the tooltip would cover it.
            .help(model.asksForMicrophone || note != nil ? "" : tr("Start recording", "녹음 시작"))
            .accessibilityLabel(tr("Start recording", "녹음 시작"))
            // The box draws the outline that darkens under the pointer, around the button.
            .reportsHover(to: $hoveringRecord)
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
                SlidingText(settings.timing.title(.current), alignment: .center)
                    .frame(width: 110)
                    .font(.system(size: 12))
                    // Text sits a little high in its line: down to the middle of the icons beside it.
                    .offset(y: 0.5)
                    // Only the colour follows the pointer: an animated hover also slid the word.
                    .hoverTint(hoveringTiming, rest: Palette.secondary, over: Palette.text)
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
            .accessibilityLabel(tr("Transcribe", "텍스트 변환") + ": " + settings.timing.title(.current))
            .accessibilityHint(tr("Click for the next option", "눌러서 다음 항목으로 변경"))
            Spacer()
            // At 13 it is as tall as the grid at 15.
            HoverIconButton(systemImage: "power", size: 13, label: tr("Quit Tact", "Tact 종료")) { actions.quit() }
        }
        .frame(height: 30)
        // Down through the popover's bottom padding too, so the closing picker never shows below it.
        .background { Palette.background.padding(.bottom, -16) }
        .padding(.top, -2)
    }
}

/// A few words under the button or the recorder.
private struct Remark: View {
    let text: String
    var color = Palette.secondary

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.top, -6)
    }
}

/// The + at the top right of the popover, which turns into the × that goes back from the new meeting.
private struct NewMeetingButton: View {
    let isOpen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = isOpen ? tr("Close new meeting", "새 회의 닫기") : tr("New meeting", "새 회의")
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .regular))
                // Turns around its own middle.
                .frame(width: 28, height: 28)
                .rotationEffect(.degrees(isOpen ? 45 : 0))
                .animation(Motion.cards, value: isOpen)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableIcon)
        .opacity(hovering ? 1 : 0.75)
        .tracksHover($hovering)
        .help(label)
        .accessibilityLabel(label)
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
