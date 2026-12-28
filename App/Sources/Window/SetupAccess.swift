import DesignSystem
import SwiftUI

/// The first card: the microphone and system audio, allowed while the models download.
struct SetupAccess: View {
    @Environment(RecordingAccess.self) private var access
    /// Opened again, after the setup.
    let again: Bool

    /// Opened again with nothing left to allow.
    private var settled: Bool { again && access.microphone == .allowed && access.systemAudio == .allowed }

    var body: some View {
        IntroPage(
            title: settled ? tr("Recording is allowed", "녹음 권한이 켜져 있어요") : tr("Allow recording permissions", "녹음 권한을 허용해 주세요"),
            note: settled ? tr("Tact can record any meeting right away.", "어떤 회의든 바로 녹음할 수 있어요.")
                : tr("macOS only asks once. Enable them now so you don't have to restart Tact right before a call.",
                     "처음 한 번만 허용해 두면 돼요. 지금 설정해 두면 회의 직전에 앱을 다시 실행할 일이 없어요.")
        ) {
            IntroRows(spacing: 14) {
                microphone
                systemAudio
            }
            if access.systemAudio != .allowed {
                IntroWords(text: Text(tr("Only recording in-person meetings? You can enable system audio later.",
                                         "대면 회의만 녹음한다면 시스템 오디오는 나중에 허용해도 돼요.")))
                    .padding(.top, 14)
            }
        }
        .animation(Motion.swap, value: access.microphone)
        .animation(Motion.swap, value: access.systemAudio)
        .animation(Motion.swap, value: access.asked)
    }

    private var microphone: some View {
        IntroRow(title: tr("Microphone", "마이크"),
                 note: tr("Captures your voice and people in the room. Required for all meetings.",
                          "내 목소리와 주변 회의실 소리를 녹음해요. 모든 회의에 필요해요.")) { room in
            IntroScene(left: [Someone.me, Someone.team[1]], right: [Someone.team[2], Someone.team[3]], room: room)
        } control: {
            if access.microphone == .allowed {
                allowed
            } else {
                ActionButton(tr("Allow…", "허용…")) { access.allowMicrophone() }
            }
        }
    }

    private var systemAudio: some View {
        IntroRow(title: tr("System audio", "시스템 오디오"),
                 note: tr("Captures remote audio from Zoom, Meet, and other calls.\nTact only records audio—never your screen.",
                          "Zoom, Meet 등에서 상대방 목소리를 녹음해요.\n화면은 저장하지 않고 소리만 기록해요.")) { room in
            IntroScene(left: [Someone.me], screen: Array(Someone.team.dropFirst()), room: room)
        } control: {
            systemAudioControl
        } more: {
            if access.systemAudio != .allowed {
                steps.padding(.top, 14)
            }
        }
    }

    @ViewBuilder private var systemAudioControl: some View {
        switch access.systemAudio {
        case .allowed:
            allowed
        case .needsReopening:
            HStack(spacing: Space.tight) {
                // Tact can't tell whether the switch was turned on: the way back to it stays.
                ActionButton(tr("Open System Settings", "시스템 설정 열기"), systemImage: "gearshape", kind: .quiet, iconOnly: true) {
                    access.openSystemAudioSettings()
                }
                ActionButton(tr("Reopen Tact", "Tact 다시 열기"), kind: .primary) { access.reopenTact() }
            }
        case .notAllowed:
            ActionButton(tr("Allow…", "허용…")) { access.allowSystemAudio() }
        }
    }

    private var allowed: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
            Text(tr("Allowed", "허용됨")).textRole(.body)
        }
        .foregroundStyle(Palette.secondary)
        .frame(height: Metrics.control)
    }

    // MARK: Steps

    /// The step to do now. The ones before it are done, as far as Tact can tell.
    private var step: Int {
        switch access.systemAudio {
        case .needsReopening, .allowed: 2
        case .notAllowed: access.asked ? 1 : 0
        }
    }

    private var steps: some View {
        let lines = [
            // macOS shows its own window only the first time. After that Tact opens System Settings itself.
            access.askedBefore
                ? tr("Click Allow to open System Settings.", "허용을 누르면 시스템 설정이 열려요.")
                : tr("Click Allow, then click Open System Settings in the macOS prompt.",
                     "허용을 누른 뒤 macOS 창에서 ‘시스템 설정 열기’를 눌러 주세요."),
            tr("Turn on Tact under “Screen & System Audio Recording”.", "‘화면 및 시스템 오디오 녹음’ 목록에서 Tact를 켜 주세요."),
            again ? tr("Come back and reopen Tact.", "돌아와서 Tact를 다시 실행해 주세요.")
                : tr("Come back and reopen Tact. Your download will resume automatically.", "돌아와서 Tact를 다시 실행해 주세요. 다운로드는 이어서 진행돼요."),
        ]
        return VStack(alignment: .leading, spacing: Space.small) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group {
                        if index < step {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                        } else {
                            Text(verbatim: "\(index + 1)").textRole(.secondary, emphasized: index == step)
                        }
                    }
                    .frame(width: 12)
                    Text(line).textRole(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(index == step ? Palette.text : Palette.secondary)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
