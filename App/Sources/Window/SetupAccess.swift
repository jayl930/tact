import DesignSystem
import SwiftUI

/// The first card of the setup: the microphone and system audio, allowed while the models download.
/// In place of a picture, and the only card whose top half is used.
struct SetupAccess: View {
    @Environment(RecordingAccess.self) private var access
    let height: CGFloat

    /// Only the drawings give way in a small window, both alike, so the titles stay on one line.
    private var pictureHeight: CGFloat {
        max(72, 164 - (IntroStage.size.height - height))
    }

    var body: some View {
        HStack(spacing: Space.medium) {
            half(tr("Microphone", "마이크"),
                 note: tr("Your voice and the people in the room.", "내 목소리와 회의실에 있는 사람들의 소리예요.")) {
                HStack(spacing: 14) {
                    Avatar(initial: tr("M", "나"), color: Palette.person(7), size: 52, ring: .clear)
                    HStack(spacing: 3) {
                        ForEach(Array([8, 16, 26, 14, 20, 9].enumerated()), id: \.offset) { _, height in
                            Capsule().fill(Palette.text).frame(width: 3, height: CGFloat(height))
                        }
                    }
                }
            } control: {
                if access.microphone == .allowed {
                    allowed
                } else {
                    WideButton(title: tr("Allow…", "허용…")) { access.allowMicrophone() }
                }
            }
            half(tr("System audio", "시스템 오디오"), note: systemAudioNote) {
                HStack(spacing: Space.small) {
                    ForEach(SetupAccess.callers, id: \.color) { caller in
                        Avatar(initial: caller.initial, color: Palette.person(caller.color), size: 30, ring: .clear)
                    }
                }
                .frame(width: 150, height: 92)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.outline, lineWidth: 1.5))
            } control: {
                systemAudioControl
            }
        }
        .frame(width: IntroStage.size.width, height: height)
        .animation(Motion.swap, value: access.microphone)
        .animation(Motion.swap, value: access.systemAudio)
    }

    /// Made up, as in the other cards.
    private static var callers: [(initial: String, color: Int)] {
        [(tr("A", "민"), 1), (tr("D", "도"), 2), (tr("S", "서"), 3)]
    }

    private var systemAudioNote: String {
        if access.systemAudio == .needsReopening {
            return tr("Turned it on in System Settings? It works once Tact reopens. The download picks up where it left off.",
                      "시스템 설정에서 켰다면 Tact를 다시 열어 주세요. 다운로드는 이어서 받아요.")
        }
        return tr("The other side on Zoom or Meet. macOS says “Screen & System Audio Recording”, but Tact keeps only the sound.",
                  "Zoom, Meet의 상대방 소리예요. macOS에는 ‘화면 및 시스템 오디오 녹음’으로 나오지만 소리만 저장해요.")
    }

    @ViewBuilder private var systemAudioControl: some View {
        switch access.systemAudio {
        case .allowed:
            allowed
        case .needsReopening:
            HStack(spacing: Space.small) {
                WideButton(title: tr("Reopen Tact", "Tact 다시 열기")) { access.reopenTact() }
                ActionButton(tr("Open System Settings", "시스템 설정 열기"), systemImage: "gearshape", iconOnly: true, size: 32) {
                    access.openSystemAudioSettings()
                }
            }
        case .notAllowed:
            WideButton(title: tr("Allow…", "허용…")) { access.allowSystemAudio() }
        }
    }

    private var allowed: some View {
        Label(tr("Allowed", "허용됨"), systemImage: "checkmark")
            .textRole(.body)
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
    }

    private func half(_ title: String, note: String, @ViewBuilder picture: () -> some View,
                      @ViewBuilder control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            picture()
                .scaleEffect(min(1, pictureHeight / 112))
                .frame(maxWidth: .infinity)
                .frame(height: pictureHeight)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(note)
                .textRole(.secondary)
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Spacer(minLength: 10)
            control()
        }
        .padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.hairline))
    }
}

/// A button as wide as the box it is in.
private struct WideButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(hovering ? Palette.off : Palette.control, in: RoundedRectangle(cornerRadius: Radius.control))
                .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
    }
}
