import DesignSystem
import SwiftUI
import TactCore

/// The two choices worth knowing: how the meeting is held, and when it is transcribed.
struct IntroChoices: View {
    /// The ones to pick by hand. Automatic is in the note: it is one of these in the end.
    private static let modes: [MeetingMode] = [.inPerson, .online, .hybrid]
    private static let gap: CGFloat = 14

    var body: some View {
        IntroPage(title: tr("Pick what fits your meeting", "회의 방식에 맞게 선택해요"),
                  note: tr("Automatic detects in-person vs. online meetings for you, or pick a mode before recording.",
                           "‘자동’으로 두면 대면·온라인 회의를 알아서 구분해요. 녹음 전에 직접 선택할 수도 있어요.")) {
            // Apart from the words under them, so all three are as tall however long those are.
            HStack(spacing: Self.gap) {
                ForEach(Self.modes, id: \.self) { mode in
                    IntroStage { picture(of: mode, in: $0) }
                }
            }
            .frame(minHeight: 88, maxHeight: .infinity)
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(Self.modes, id: \.self) { mode in
                    IntroColumn(title: mode.title(.current), note: what(mode))
                }
            }
            .padding(.top, 14)
            Hairline().padding(.top, 20).padding(.bottom, Space.standard)
            Text(tr("When to transcribe", "변환 시점")).font(.system(size: 14, weight: .semibold)).padding(.bottom, 10)
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(TranscriptionTiming.allCases, id: \.self) { timing in
                    IntroColumn(title: timing.title(.current), note: when(timing), size: 13)
                }
            }
        }
    }

    @ViewBuilder private func picture(of mode: MeetingMode, in room: CGSize) -> some View {
        let team = Someone.team
        switch mode {
        case .inPerson:
            IntroScene(left: [team[0], team[1]], right: [team[2], team[3]], room: room)
        case .auto, .online:
            IntroScene(left: [Someone.me], screen: Array(team.dropFirst()), room: room)
        case .hybrid:
            IntroScene(left: [Someone.me, Someone.colleague], screen: [team[1], team[3]], room: room)
        }
    }

    private func what(_ mode: MeetingMode) -> String {
        switch mode {
        case .auto: tr("In person or online, told by itself.", "대면인지 온라인인지\n알아서 구분해요.")
        case .inPerson: tr("Everyone in one room.\nRecords your microphone only.", "같은 공간에 모였을 때\n마이크로만 녹음해요.")
        case .online: tr("On Zoom or Meet.\nRecords remote audio too.", "Zoom·Meet 등 화상 회의일 때\n상대방 소리도 함께 녹음해요.")
        case .hybrid: tr("Some in the room, some online.\nRecords both mic and system audio.", "대면과 온라인이 섞였을 때\n마이크와 시스템 오디오를 모두 녹음해요.")
        }
    }

    private func when(_ timing: TranscriptionTiming) -> String {
        switch timing {
        case .immediately: tr("Starts as soon as you stop recording.", "녹음을 멈추면 바로 변환해요.")
        case .onReturn: tr("Close your Mac and go. Starts when you reopen it.", "MacBook을 닫고 이동해도 돼요.\n다시 열면 변환을 시작해요.")
        case .manual: tr("Starts only when you click Transcribe.", "변환 버튼을 직접 누를 때만 변환해요.")
        }
    }
}

/// One of the columns of words under a picture.
struct IntroColumn: View {
    let title: String
    let note: String
    /// The note with an icon in it.
    var words: Text?
    var size: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: size, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            IntroWords(text: words ?? Text(note))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(title + ", " + note)
    }
}
