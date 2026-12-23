import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Four cards for while the models download: allowing the microphone and system audio, recording from
/// the menu bar, where a meeting is saved, and teaching a voice. Everything else is in the guide on the website.
struct SetupIntro<Status: View>: View {
    /// The height the cards have. In a low window the picture shrinks, so the download stays in view.
    let height: CGFloat
    let skip: () -> Void
    /// How far the download is; stays below the cards.
    @ViewBuilder let status: () -> Status
    @State private var card = IntroCard.access

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                stage
                text.padding(.top, 20)
            }
            .id(card)
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
            controls.padding(.top, 18)
            Hairline().padding(.top, 18).padding(.bottom, Space.standard)
            status()
        }
        .frame(width: IntroStage.size.width)
    }

    private var scale: CGFloat {
        // What the text, the buttons and the progress take under the picture.
        let below: CGFloat = 207
        return height > 0 ? min(1, max(0.5, (height - below) / IntroStage.size.height)) : 1
    }

    @ViewBuilder private var stage: some View {
        if card == .access {
            // Its words and buttons are real, so in a small window they keep their size.
            SetupAccess()
                .frame(width: IntroStage.size.width, height: IntroStage.size.height * scale)
        } else {
            picture
                .frame(width: IntroStage.size.width, height: IntroStage.size.height, alignment: .topLeading)
                .background(Palette.sidebar)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.hairline))
                // A picture of the app, not the app: the text under it says what it shows.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .scaleEffect(scale)
                .frame(width: IntroStage.size.width, height: IntroStage.size.height * scale)
        }
    }

    @ViewBuilder private var picture: some View {
        switch card {
        case .access: EmptyView()
        case .record: IntroRecordPicture()
        case .saving: IntroSavingPicture()
        case .voices: IntroVoicePicture()
        }
    }

    private var text: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(card.title)
                    .textRole(.title)
                    .accessibilityAddTraits(.isHeader)
                Text(card.note)
                    .textRole(.body)
                    .lineSpacing(3)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if card == .saving {
                IntroFolder()
            }
        }
        // The same for every card, so the buttons under it stay where they are.
        .frame(minHeight: 70, alignment: .top)
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(IntroCard.allCases, id: \.self) { other in
                    Circle()
                        .fill(other == card ? Palette.on : Palette.off)
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(tr("\(card.rawValue + 1) of \(IntroCard.allCases.count)", "\(IntroCard.allCases.count)개 중 \(card.rawValue + 1)번째"))
            HStack {
                // A quiet button's text lines up with the card's edge.
                if let previous = card.previous {
                    ActionButton(tr("Back", "이전"), kind: .quiet) { show(previous) }.padding(.leading, -Space.medium)
                } else {
                    ActionButton(tr("Skip", "건너뛰기"), kind: .quiet, action: skip).padding(.leading, -Space.medium)
                }
                Spacer()
                if let next = card.next {
                    ActionButton(tr("Next", "다음")) { show(next) }
                } else {
                    ActionButton(tr("Open the guide", "가이드 보기"), systemImage: "arrow.up.right", kind: .quiet, action: Guide.open)
                        .padding(.trailing, -Space.medium)
                }
            }
        }
        // Buttons that take each other's place change at once; fading, their words overlapped.
        .transaction { $0.animation = nil }
    }

    private func show(_ next: IntroCard) {
        withAnimation(Motion.page) { card = next }
    }
}

enum IntroCard: Int, CaseIterable {
    case access, record, saving, voices

    var previous: Self? { Self(rawValue: rawValue - 1) }
    var next: Self? { Self(rawValue: rawValue + 1) }

    @MainActor var title: String {
        switch self {
        case .access: tr("Turn on recording first", "녹음 권한부터 켜 주세요")
        case .record: tr("Record from the menu bar", "메뉴 막대에서 바로 녹음해요")
        case .saving: tr("Everything is saved in Tact", "회의록은 Tact에 저장돼요")
        case .voices: tr("Name a voice once", "목소리는 한 번만 알려 주세요")
        }
    }

    @MainActor var note: String {
        switch self {
        case .access:
            tr("Do it now, and you won’t be opening settings and restarting Tact right before a call.",
               "지금 켜 두면 회의 직전에 설정을 열고 Tact를 다시 켜지 않아도 돼요.")
        case .record:
            tr("Click the Tact icon and press Record, or press ⌥⇧R. The same shortcut stops it.",
               "Tact 아이콘을 눌러 녹음하거나 ⌥⇧R을 누르세요. 한 번 더 누르면 정지해요.")
        case .saving:
            tr("Add a folder, now or later, to also save transcripts or summaries as Markdown for your AI tools.",
               "폴더를 추가하면 회의록이나 요약을 AI가 읽기 좋은 Markdown 파일로도 저장할 수 있어요. 나중에 해도 돼요.")
        case .voices:
            tr("Click a speaker, pick who it is, then Learn voice. Tact names them in later meetings.",
               "참석자를 눌러 누구인지 고르고 목소리 학습을 누르세요. 다음 회의부터는 이름이 자동으로 붙어요.")
        }
    }
}

/// Beside the saving card's title: adds a folder, then says which one.
private struct IntroFolder: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue

    var body: some View {
        if let folder = library.folders.last {
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(Palette.secondary)
                Text(place(of: folder))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
            }
            .textRole(.secondary)
            .frame(maxWidth: 180, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: Metrics.control)
            .help(folder.path)
        } else {
            ActionButton(tr("Add folder", "폴더 추가"), systemImage: "folder") { FolderChooser.choose(for: queue) }
        }
    }

    /// "Documents › Meetings", with the names Finder shows.
    private func place(of folder: Folder) -> String {
        let parent = folder.url.deletingLastPathComponent().path
        return FileManager.default.displayName(atPath: parent) + " › " + folder.name
    }
}
