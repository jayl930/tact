import DesignSystem
import SwiftUI
import TactCore

/// The cards for while the models download: allowing the microphone and system audio, recording from the
/// menu bar, where a meeting is saved, teaching a voice, summaries, and where Tact is once it is ready.
/// Everything else is in the guide on the website. `IntroAgain` shows them later too.
struct SetupIntro<Status: View>: View {
    @Environment(RecordingAccess.self) private var access
    /// Everything is installed, so the last card can open the window.
    let ready: Bool
    /// Opened again from the sidebar: nothing to skip, and no download below.
    var again = false
    let skip: () -> Void
    let finish: () -> Void
    /// How far the download is; stays below the cards.
    @ViewBuilder let status: () -> Status
    @State private var card = IntroCard.access

    var body: some View {
        VStack(spacing: 0) {
            // In a low window the card scrolls, so its buttons and the download stay in view.
            ZStack {
                IntroScroll { page.frame(width: IntroMetrics.width, alignment: .topLeading) }
                    .id(card)
                    .transition(Motion.arrival)
            }
            .frame(maxHeight: IntroMetrics.height)
            controls.padding(.top, 18)
            if !again {
                // The last card has its own button for this. The line keeps its room, so nothing above moves.
                VStack(spacing: 0) {
                    Hairline().padding(.top, 18).padding(.bottom, Space.standard)
                    status()
                }
                .opacity(finishes ? 0 : 1)
                .allowsHitTesting(!finishes)
                .accessibilityHidden(finishes)
            }
        }
        .frame(width: IntroMetrics.width)
    }

    private var finishes: Bool { ready && card.next == nil }

    @ViewBuilder private var page: some View {
        switch card {
        case .access: SetupAccess(again: again)
        case .controls: IntroControls()
        case .choices: IntroChoices()
        case .saving: IntroSaving()
        case .voices: IntroVoices()
        case .plugins: IntroPlugins()
        case .ready: IntroReady(ready: ready, again: again)
        }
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
                } else if !again {
                    ActionButton(tr("Skip", "건너뛰기"), kind: .quiet, action: skip).padding(.leading, -Space.medium)
                }
                Spacer()
                if let next = card.next {
                    ActionButton(tr("Next", "다음"), kind: card == .access && allowed && !again ? .primary : .secondary) { show(next) }
                } else if ready {
                    ActionButton(again ? tr("Done", "완료") : tr("Get started", "시작하기"), kind: .primary, action: finish)
                }
            }
        }
        // Buttons that take each other's place change at once; fading, their words overlapped.
        .transaction { $0.animation = nil }
    }

    /// Nothing is left to do on the first card.
    private var allowed: Bool { access.microphone == .allowed && access.systemAudio == .allowed }

    private func show(_ next: IntroCard) {
        withAnimation(Motion.page) { card = next }
    }
}

enum IntroCard: Int, CaseIterable {
    case access, controls, choices, saving, voices, plugins, ready

    var previous: Self? { Self(rawValue: rawValue - 1) }
    var next: Self? { Self(rawValue: rawValue + 1) }
}

enum IntroMetrics {
    static let width: CGFloat = 524
    /// Every card has this much room, so the buttons under it stay where they are.
    static let height: CGFloat = 430
    /// Around the cards in the window's panel.
    static let margins = EdgeInsets(top: 40, leading: 28, bottom: 28, trailing: 28)
}

// MARK: Parts of a card

/// Scrolls a card that is taller than its room, and fades its lower edge while there is more below: a
/// picture can end right at the edge and look like the end.
private struct IntroScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var more = false

    var body: some View {
        ScrollView {
            content().onGeometryChange(for: Bool.self) { card in
                // What is in view, in the card's own coordinates.
                card.size.height > (card.bounds(of: .scrollView)?.maxY ?? .infinity) + 1
            } action: { more = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(onAppear: true)
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, more ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 40)
            }
        }
        .animation(Motion.swap, value: more)
    }
}

/// A card: what it is about, and the rest below.
struct IntroPage<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textRole(.title)
                .accessibilityAddTraits(.isHeader)
            Text(note)
                .textRole(.body)
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, 18)
            content()
        }
    }
}

/// One thing in a card's list: what it is, what it is for, and its button at the far end.
struct IntroRow<Control: View, More: View>: View {
    let icon: String
    let title: String
    let note: String
    var padding: CGFloat = 20
    @ViewBuilder let control: () -> Control
    /// Under the note, as wide as the row.
    @ViewBuilder let more: () -> More

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .frame(width: 20, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: Space.standard) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 14, weight: .semibold))
                        Text(note)
                            .textRole(.secondary)
                            .lineSpacing(3)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    control()
                }
                more()
            }
        }
        .padding(.vertical, padding)
    }
}

extension IntroRow where More == EmptyView {
    init(icon: String, title: String, note: String, padding: CGFloat = 20, @ViewBuilder control: @escaping () -> Control) {
        self.init(icon: icon, title: title, note: note, padding: padding, control: control, more: { EmptyView() })
    }
}

/// A line under a picture, for what it doesn't show.
struct IntroNote: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 11)).frame(width: 16).accessibilityHidden(true)
            Text(text).lineLimit(1)
        }
        .textRole(.secondary)
        .foregroundStyle(Palette.secondary)
        .frame(height: 24)
    }
}

// MARK: Saving

/// Where a meeting is kept, and for how long its audio is.
private struct IntroSaving: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        IntroPage(title: tr("Everything is saved in Tact", "모든 기록은 Tact에 저장돼요"),
                  note: tr("Saved in Tact by default. Add a folder only if you also want Markdown files.",
                           "기본으로 Tact에 저장돼요. 별도 파일로도 남기고 싶을 때만 폴더를 추가해 주세요.")) {
            Hairline()
            IntroRow(icon: "doc.text", title: SavePlace.tactName,
                     note: tr("Transcripts and summaries stay right here.\nRead, search, and play them back anytime.",
                              "대화와 요약은 항상 여기에 있어요.\n읽고, 검색하고, 다시 들을 수 있어요.")) {
                Text(tr("Always", "항상"))
                    .textRole(.body)
                    .foregroundStyle(Palette.secondary)
                    .frame(height: Metrics.control)
            }
            Hairline()
            IntroRow(icon: "folder", title: tr("Folder", "폴더"),
                     note: tr("Also saves as Markdown files—easy to use with\nAI tools or other apps. Each meeting can have its own folder.",
                              "Markdown 파일로도 저장해요.\nAI 도구에 넘기거나 다른 앱에서 열기 좋아요.")) {
                IntroFolder()
            }
            Hairline()
            IntroRow(icon: "waveform", title: tr("Keep audio", "오디오 보관"),
                     note: tr("Audio is deleted after this period.\nNotes and transcripts always stay.",
                              "이 기간이 지나면 오디오만 삭제돼요.\n텍스트 기록은 계속 남아요.")) {
                PopUpValue(label: tr("Keep audio", "오디오 보관"), value: settings.keepRecordings.title, width: 140) {
                    ForEach(AppSettings.KeepRecordings.allCases, id: \.self) { time in
                        MenuRow(time.title, trailing: time == settings.keepRecordings ? "checkmark" : nil) {
                            settings.keepRecordings = time
                        }
                    }
                }
            }
            Hairline()
        }
    }
}

/// Adds a folder, then says which one.
private struct IntroFolder: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue

    var body: some View {
        if let folder = library.folders.last {
            HStack(spacing: 6) {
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
            ActionButton(tr("Add folder", "폴더 추가")) { FolderChooser.choose(for: queue) }
        }
    }

    /// "Documents › Meetings", with the names Finder shows.
    private func place(of folder: Folder) -> String {
        let parent = folder.url.deletingLastPathComponent().path
        return FileManager.default.displayName(atPath: parent) + " › " + folder.name
    }
}

// MARK: Ready

/// The last card: where Tact is from now on, the shortcut, and the guide.
private struct IntroReady: View {
    let ready: Bool
    let again: Bool

    private var title: String {
        again ? tr("Tact is in the menu bar", "Tact는 메뉴 막대에 있어요")
            : ready ? tr("Tact is ready", "이제 Tact를 쓸 수 있어요") : tr("Only the setup is left", "이제 준비만 끝나면 돼요")
    }

    private var note: String {
        again ? tr("Start a recording from the menu bar anytime.", "언제든 메뉴 막대에서 녹음을 시작해 보세요.")
            : ready ? tr("Try a quick recording to see how Tact works.", "짧게 한 번 녹음해 보면 작동 방식을 바로 확인할 수 있어요.")
            : tr("You can start as soon as it’s done.", "끝나는 대로 바로 시작할 수 있어요.")
    }

    var body: some View {
        IntroPage(title: title, note: note) {
            IntroMenuBarPicture().padding(.bottom, 6)
            IntroRow(icon: "mic", title: tr("Start and stop recording", "녹음 시작과 정지"),
                     note: tr("Works in any app, without opening Tact.", "어느 앱에서나 Tact를 열지 않고 쓸 수 있어요."),
                     padding: Space.standard) {
                Text(verbatim: "⌥⇧R")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                    .frame(height: Metrics.control)
            }
            Hairline()
            IntroRow(icon: "doc.text", title: tr("Guide", "가이드"),
                     note: tr("Find everything you just saw—and more—in the online guide.", "방금 본 내용과 자세한 사용법은 웹사이트 가이드에서 볼 수 있어요."),
                     padding: Space.standard) {
                ActionButton(tr("Open the guide", "가이드 보기"), action: Guide.open)
            }
        }
    }
}
