import DesignSystem
import SwiftUI
import TactCore

/// One question about a meeting, in two lines: record it, or stop now that it is over. Or a notice about the
/// recording. The name opens the list of saved meetings; the × shows under the pointer. One size, so nothing
/// moves when another meeting is picked.
struct MeetingCard: View {
    static let width: CGFloat = 250
    static let height: CGFloat = 48
    /// Room for the shadow beside and below the card, and above it for the ×.
    static let margin: CGFloat = 24
    static let topMargin: CGFloat = 10

    @Environment(MeetingAsker.self) private var asker
    @State private var hoveringAction = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 9) {
            Image("AppMark")
                .resizable()
                .frame(width: 20, height: 20)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .textRole(.section)
                    .lineLimit(1)
                line
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !onlyTells {
                action
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .frame(width: Self.width, height: Self.height)
        .foregroundStyle(Palette.text)
        .background {
            shape
                .fill(Palette.background)
                .shadow(color: .black.opacity(0.14), radius: 1, y: 0.5)
                .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
        }
        .overlay { shape.strokeBorder(Palette.popoverEdge, lineWidth: 1) }
        .contentShape(shape)
        .contextMenu {
            if case .started(let app) = asker.shown {
                Button(tr("Don’t ask for \(MeetingAsker.name(of: app))", "\(MeetingAsker.name(of: app))에서는 묻지 않기")) {
                    asker.stopAsking(for: app)
                }
            }
        }
        .overlay(alignment: .topLeading) { close.offset(x: -7, y: -7) }
        .accessibilityElement(children: .contain)
        // It comes like the popover, only fading in where it is, but slower: nobody asked for it.
        .opacity(asker.cardIsIn ? 1 : 0)
        .padding(.top, Self.topMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .menuHost()
    }

    /// Still recording, perhaps for nothing: the button is Stop, and the × keeps recording.
    private var offersStop: Bool {
        asker.shown == .ended || asker.shown == .forgotten || asker.shown == .notice(.slept)
    }

    /// Nothing to answer, so no button.
    private var onlyTells: Bool {
        if case .notice = asker.shown { !offersStop } else { false }
    }

    private var title: String {
        switch asker.shown {
        case .ended: tr("Meeting ended", "회의가 끝났어요")
        case .forgotten: tr("Still recording", "아직 녹음 중이에요")
        case .notice(.slept): tr("Your Mac was asleep", "Mac이 잠들었어요")
        case .notice(.micLost): tr("The microphone stopped", "마이크가 끊겼어요")
        case .notice(.micSilent): tr("Microphone is silent", "마이크 소리가 들리지 않아요")
        case .notice(.systemAudioLost): tr("System audio stopped", "시스템 오디오가 끊겼어요")
        case .notice(.systemAudioSilent): tr("System audio is silent", "시스템 오디오가 조용해요")
        case .notice(.lowSpace): tr("Disk almost full", "저장 공간이 부족해요")
        case .started, nil: tr("Record this meeting?", "회의를 녹음할까요?")
        }
    }

    @ViewBuilder private var line: some View {
        switch asker.shown {
        case .ended, .forgotten: RecordingLine(name: asker.recordingTitle)
        case .notice(.slept): RecordingLine(name: tr("Recording again", "다시 녹음 중"))
        case .notice(.micLost): NoticeLine(text: tr("Recording system audio only", "시스템 오디오만 녹음하고 있어요"))
        case .notice(.systemAudioLost): NoticeLine(text: tr("Recording the mic only", "마이크만 녹음하고 있어요"))
        case .notice(.micSilent), .notice(.systemAudioSilent): NoticeLine(text: tr("Check that it isn't muted", "음소거되어 있는지 확인해 주세요"))
        case .notice(.lowSpace): NoticeLine(text: tr("The recording may stop early", "녹음이 멈출 수 있어요"))
        case .started, nil: MeetingCardPick()
        }
    }

    private var action: some View {
        Button { offersStop ? asker.stop() : asker.record() } label: {
            Group {
                if offersStop {
                    Image(systemName: "stop.fill").font(.system(size: 9))
                } else {
                    MiniWave()
                }
            }
            .frame(width: 44, height: Metrics.control)
            .background(Palette.faint, in: Capsule())
            .overlay {
                Capsule().strokeBorder(hoveringAction ? Palette.outlineHover : Palette.outline, lineWidth: 1.5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .tracksHover($hoveringAction)
        // Gone from under a still pointer, it reports no exit.
        .onDisappear { hoveringAction = false }
        .accessibilityLabel(offersStop ? tr("Stop and save", "정지하고 저장") : tr("Record", "녹음"))
    }

    private var close: some View {
        Button { asker.dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Palette.text)
                .frame(width: 18, height: 18)
                .background(Palette.control, in: Circle())
                .overlay { Circle().strokeBorder(Palette.popoverEdge, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.pressableIcon)
        .opacity(asker.pointerIsOn ? 1 : 0)
        .animation(Motion.hovering(asker.pointerIsOn), value: asker.pointerIsOn)
        .help(offersStop ? tr("Keep recording", "계속 녹음") : "")
        .accessibilityLabel(offersStop ? tr("Keep recording", "계속 녹음") : tr("Close", "닫기"))
    }
}

/// The meeting Record would start, and the list to pick another from.
private struct MeetingCardPick: View {
    @Environment(MeetingAsker.self) private var asker
    @Environment(Library.self) private var library
    @State private var hovering = false

    var body: some View {
        @Bindable var asker = asker
        let picked = library.meetings.first { $0.id == asker.meetingID }
        let name = picked?.name ?? tr("New meeting", "새 회의")
        let lit = hovering || asker.listShown
        Button { asker.listShown.toggle() } label: {
            HStack(spacing: Space.tight) {
                Text(name).textRole(.small).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
            }
            // Another meeting: the new name fades in and the old one is gone, so the two never overlap.
            .id(name)
            .transition(Motion.arrival)
            .foregroundStyle(lit ? Palette.text : Palette.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(asker.listShown ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: Space.tight))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tracksHover($hovering)
        .animation(Motion.swap, value: name)
        .animation(Motion.swap, value: asker.listShown)
        .padding(.leading, -5)
        .help(name)
        .accessibilityLabel(tr("Meeting: \(name)", "회의: \(name)"))
        .tactMenu(isPresented: $asker.listShown, width: 180) { height in
            ScrollingMenu(height: height) {
                ForEach(library.meetings) { meeting in
                    MenuRow(meeting.name, trailing: meeting.id == picked?.id ? "checkmark" : nil) { asker.pick(meeting) }
                        .help(meeting.name)
                }
                if !library.meetings.isEmpty {
                    MenuDivider()
                }
                MenuRow(title: tr("New meeting", "새 회의"), trailing: picked == nil ? "checkmark" : nil) {
                    asker.pick(nil)
                } icon: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                }
            }
        }
    }
}

/// What is still being recorded, and for how long.
private struct RecordingLine: View {
    @Environment(MeetingAsker.self) private var asker
    let name: String

    var body: some View {
        HStack(spacing: 0) {
            Text(name).lineLimit(1)
            // It rests once answered, and while the card is away.
            TimelineView(.animation(minimumInterval: 0.5, paused: !asker.isAsking || !asker.cardIsIn)) { _ in
                Text(" · \(RecorderRow.format(asker.length))")
                    .monospacedDigit()
                    .contentTransition(.identity)
            }
            .fixedSize()
        }
        .textRole(.small)
        .foregroundStyle(Palette.secondary)
        .frame(height: 16)
    }
}

/// What to know about the recording, or to do about it.
private struct NoticeLine: View {
    let text: String

    var body: some View {
        Text(text)
            .lineLimit(1)
            .textRole(.small)
            .foregroundStyle(Palette.secondary)
            .frame(height: 16)
    }
}
