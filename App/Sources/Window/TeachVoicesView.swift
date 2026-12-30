import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// People › Teach voices: from an audio file with several people in it. Tact splits it by voice, and each gets a
/// row, to hear it, say who it is and learn it. A note's voices are learned in the note.
struct TeachVoicesView: View {
    @Environment(VoiceListener.self) private var listener
    let session: TeachingSession
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TeachHeader(session: session, back: tr("Back to People", "사람으로 돌아가기"), done: done)
            switch session.phase {
            case .idle:
                FileDrop(pick: session.analyze)
            case .analyzing(let fraction):
                Splitting(fraction: fraction, cancel: session.reset)
            case .failed(let message):
                VStack(spacing: Space.medium) {
                    Text(ErrorText.show(message)).textRole(.body).foregroundStyle(Palette.warning)
                    ActionButton(tr("Choose another file…", "다른 파일 선택…"), action: session.reset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                TeachVoices(session: session) { voice, person in session.setPerson(person, for: voice.id) }
            }
        }
        .onLeave(listener.stop)
    }
}

/// The name a person goes by here: "Me" for the user, as everywhere they are one of the speakers.
@MainActor func teachName(_ person: Person) -> String {
    person.isMe ? tr("Me", "나") : person.name
}

/// The top of a page that teaches voices: the way back, its title, and "Learn all" once there are several to learn.
struct TeachHeader: View {
    let session: TeachingSession
    /// What the arrow says, as it has no text.
    let back: String
    let done: () -> Void

    var body: some View {
        let ready = session.voices.filter(session.needsLearning).count
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                ActionButton(back, systemImage: "chevron.left", kind: .quiet, iconOnly: true, action: done)
                    // The arrow, not the square around it, lines up with what is under it.
                    .padding(.leading, -Space.small)
                PageTitle(tr("Teach voices", "목소리 학습"))
                Spacer(minLength: Space.small)
                // The title stays while learning, so the button keeps its size.
                if ready > 1 || (session.adding != nil && ready > 0) {
                    ActionButton(tr("Learn all \(ready)", "\(ready)명 모두 학습"), kind: .primary) { session.addAll() }
                        .disabled(session.adding != nil)
                        .transaction { $0.animation = nil }
                }
            }
            Text(note)
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Metrics.inset)
                .padding(.top, -Space.small)
                .padding(.bottom, Space.medium)
            Hairline()
        }
    }

    /// What is taught from, or before there is anything, what to do.
    private var note: String {
        session.phase == .idle
            ? tr("Drop any recording featuring these speakers. Splitting by voice takes about a minute.",
                 "등록할 사람들이 말하는 녹음 파일을 올려 주세요. 목소리별로 나누는 데 1분 정도 걸려요.")
            : session.subtitle
    }
}

/// Drop an audio file here or choose it.
private struct FileDrop: View {
    let pick: (URL) -> Void
    @State private var targeted = false

    var body: some View {
        VStack(spacing: Space.medium) {
            Image(systemName: "waveform")
                .font(.system(size: 20))
                .foregroundStyle(Palette.secondary)
                .frame(width: 44, height: 44)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12))
            Text(tr("Drop an audio file here", "여기에 오디오 파일을 끌어다 놓으세요")).textRole(.section)
            ActionButton(tr("Choose File…", "파일 선택…"), action: choose)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? Palette.rowHover : Palette.tile.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .padding(Metrics.inset)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else {
                return false
            }
            pick(url)
            return true
        } isTargeted: { targeted = $0 }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .quickTimeMovie]
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        pick(url)
    }
}

/// A file being split by voice.
private struct Splitting: View {
    let fraction: Double
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: Space.medium) {
            Text(tr("Splitting by voice…", "목소리별로 나누는 중…")).textRole(.section)
            ProgressBar(fraction: fraction).frame(width: 260)
            Text("\(Int(fraction * 100))%").textRole(.secondary).monospacedDigit().numberRoll(Int(fraction * 100))
                .foregroundStyle(Palette.secondary)
            ActionButton(tr("Cancel", "취소"), kind: .quiet, action: cancel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }
}
