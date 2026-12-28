import DesignSystem
import SwiftUI
import TactCore

/// The cards for while the models download: allowing the microphone and system audio, recording from the
/// menu bar, live captions, where a meeting is saved, teaching a voice, summaries, and where Tact is once it
/// is ready. They grow and shrink with the window as a whole. Everything else is in the guide on the website.
/// `IntroAgain` shows them later too.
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
        GeometryReader { pane in
            let scale = IntroMetrics.scale(in: pane.size, status: !again)
            // In a window too low for the download under a card at its smallest, the card scrolls.
            let size = CGSize(width: IntroMetrics.card.width,
                              height: max(0, min(IntroMetrics.height(status: !again), (pane.size.height - 40) / scale)))
            block
                .scaled(scale, from: size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var block: some View {
        VStack(spacing: 0) {
            // In a low window the card scrolls, so its buttons and the download stay in view.
            ZStack {
                IntroScroll { page }
                    .id(card)
                    .transition(Motion.arrival)
            }
            controls.padding(.top, IntroMetrics.gap)
            if !again {
                // The last card has its own button for this. The line keeps its room, so nothing above moves.
                VStack(spacing: 0) {
                    Hairline().padding(.top, 18).padding(.bottom, Space.standard)
                    status().frame(minHeight: IntroMetrics.statusHeight, alignment: .top)
                }
                .opacity(finishes ? 0 : 1)
                .allowsHitTesting(!finishes)
                .accessibilityHidden(finishes)
            }
        }
    }

    private var finishes: Bool { ready && card.next == nil }

    @ViewBuilder private var page: some View {
        switch card {
        case .access: SetupAccess(again: again)
        case .controls: IntroControls()
        case .live: IntroLive()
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
    case access, controls, live, choices, saving, voices, plugins, ready

    var previous: Self? { Self(rawValue: rawValue - 1) }
    var next: Self? { Self(rawValue: rawValue + 1) }
}

enum IntroMetrics {
    /// A card with its title and buttons is always laid out at this size, and drawn larger or smaller as a whole.
    static let card = CGSize(width: 640, height: 510)
    /// The least of that size, which fits the smallest window. There is no most: a card grows with the window.
    private static let least: CGFloat = 0.88
    /// The download, and the note under it while the Mac is prepared. Always this tall, so the buttons above
    /// stay where they are when that starts.
    static let statusHeight: CGFloat = 59

    /// A card's height, with the download and the line over it when that is shown.
    static func height(status: Bool) -> CGFloat {
        card.height + (status ? 35 + statusHeight : 0)
    }

    /// How large a card is drawn in the window's panel.
    static func scale(in pane: CGSize, status: Bool) -> CGFloat {
        let below = height(status: status) - card.height
        let fits = min(pane.width * 0.66 / card.width, (pane.height - below) * 0.74 / card.height)
        return max(least, fits)
    }

    /// Between a card's title, its body and the buttons.
    static let gap: CGFloat = 20
    /// Between a picture and the words beside it.
    static let beside: CGFloat = 28
}

// MARK: Parts of a card

/// Gives a card all the room there is. Scrolls one that needs more, and fades its lower edge while there is more
/// below: a picture can end right at the edge and look like the end.
private struct IntroScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var more = false

    var body: some View {
        GeometryReader { room in
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, minHeight: room.size.height, alignment: .topLeading)
                    .onGeometryChange(for: Bool.self) { card in
                        // What is in view, in the card's own coordinates.
                        card.size.height > (card.bounds(of: .scrollView)?.maxY ?? .infinity) + 1
                    } action: { more = $0 }
            }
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

/// A card: what it is about, and below that its body, which takes the height that is left.
struct IntroPage<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textRole(.title)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(note)
                .textRole(.body)
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, IntroMetrics.gap)
            content()
        }
    }
}

/// What a part of a card is for: its name and a few words.
struct IntroText: View {
    let title: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            IntroWords(text: Text(note))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Quiet words that take as many lines as they need.
struct IntroWords: View {
    let text: Text

    var body: some View {
        text
            .textRole(.secondary)
            .lineSpacing(3)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One thing in a card's list: a picture of it, what it is for, and its button at the far end. The rows of
/// a list share the card's height, and a picture is as tall as its row.
struct IntroRow<Picture: View, Control: View, More: View>: View {
    let title: String
    let note: String
    /// Drawn in the size it is given.
    @ViewBuilder let picture: (CGSize) -> Picture
    @ViewBuilder let control: () -> Control
    /// Under the note, as wide as the text and the button.
    @ViewBuilder let more: () -> More

    var body: some View {
        let side = (IntroMetrics.card.width * 0.41).rounded()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.large) {
                IntroText(title: title, note: note)
                control()
            }
            more()
        }
        .padding(.leading, side + IntroMetrics.beside)
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity)
        .overlay(alignment: .leading) {
            IntroStage(content: picture)
                .frame(width: side)
                .accessibilityHidden(true)
        }
    }
}

extension IntroRow where More == EmptyView {
    init(title: String, note: String, @ViewBuilder picture: @escaping (CGSize) -> Picture,
         @ViewBuilder control: @escaping () -> Control) {
        self.init(title: title, note: note, picture: picture, control: control, more: { EmptyView() })
    }
}

/// Rows that share the height there is. One with more in it than its share is as tall as that needs, and the
/// others share the rest.
struct IntroRows: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let least = least(subviews, width: proposal.width).reduce(0, +) + gaps(subviews)
        return CGSize(width: proposal.width ?? IntroMetrics.card.width, height: max(least, proposal.height ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = Self.shares(of: bounds.height - gaps(subviews), least: least(subviews, width: bounds.width))
        var top = bounds.minY
        for (row, height) in zip(subviews, heights) {
            row.place(at: CGPoint(x: bounds.minX, y: top), proposal: ProposedViewSize(width: bounds.width, height: height))
            top += height + spacing
        }
    }

    private func gaps(_ subviews: Subviews) -> CGFloat { spacing * CGFloat(max(0, subviews.count - 1)) }

    private func least(_ subviews: Subviews, width: CGFloat?) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    /// The tallest first: what it takes over an equal share is missing for the ones after it.
    private static func shares(of room: CGFloat, least: [CGFloat]) -> [CGFloat] {
        var heights = least
        var left = room
        var rows = least.count
        for row in least.indices.sorted(by: { least[$0] > least[$1] }) {
            heights[row] = max(least[row], left / CGFloat(rows))
            left -= heights[row]
            rows -= 1
        }
        return heights
    }
}
