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
            title: settled ? tr("Recording is allowed", "녹음 권한이 켜져 있어요") : tr("Turn on recording first", "녹음 권한부터 켜 주세요"),
            note: settled ? tr("Tact can record any meeting right away.", "어떤 회의든 바로 녹음할 수 있어요.")
                : tr("macOS asks for these once. Allow them now and you won’t be restarting Tact right before a call.",
                     "macOS에서 한 번만 허용하면 돼요. 지금 켜 두면 회의 직전에 Tact를 껐다 켤 일이 없어요.")
        ) {
            Hairline()
            IntroRow(icon: "mic", title: tr("Microphone", "마이크"),
                     note: tr("Your voice and the people in the room. Every meeting needs it.",
                              "내 목소리와 회의실에 있는 사람들의 소리예요. 모든 회의에 필요해요.")) {
                if access.microphone == .allowed {
                    allowed
                } else {
                    ActionButton(tr("Allow…", "허용…")) { access.allowMicrophone() }
                }
            }
            Hairline()
            IntroRow(icon: "display", title: tr("System audio", "시스템 오디오"),
                     note: tr("What the other side says on Zoom or Meet.\nTact never saves your screen, only the sound.",
                              "Zoom, Meet에서 상대방이 말하는 소리예요.\n화면은 저장하지 않고 소리만 저장해요.")) {
                systemAudioControl
            } more: {
                if access.systemAudio != .allowed {
                    steps.padding(.top, 14)
                }
            }
            Hairline()
            if access.systemAudio != .allowed {
                Text(tr("Only meeting in person? You can do system audio later.", "대면 회의만 한다면 시스템 오디오는 나중에 켜도 돼요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, 14)
            }
        }
        .animation(Motion.swap, value: access.microphone)
        .animation(Motion.swap, value: access.systemAudio)
        .animation(Motion.swap, value: access.asked)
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
                ? tr("Press Allow. System Settings opens.", "허용을 누르면 시스템 설정이 열려요.")
                : tr("Press Allow, then Open System Settings in the window macOS shows.",
                     "허용을 누르고, macOS 창에서 ‘시스템 설정 열기’를 누르세요."),
            tr("Switch on Tact under “Screen & System Audio Recording”.", "‘화면 및 시스템 오디오 녹음’ 목록에서 Tact를 켜세요."),
            again ? tr("Come back and reopen Tact.", "돌아와서 Tact를 다시 여세요.")
                : tr("Come back and reopen Tact. The download goes on from where it was.", "돌아와서 Tact를 다시 여세요. 다운로드는 이어서 받아요."),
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
