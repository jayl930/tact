import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// A transcript's text, for its scroll view: the paragraphs near what is in sight, with room over and
/// under them as tall as all the others (`TextLayout`). As the text is scrolled, paragraphs come and go
/// at the edges of that, and the ones that stay are left as they are.
struct TranscriptText<Row: View>: View {
    let layout: TextLayout
    let paragraphs: [TranscriptParagraph]
    let segments: [Segment]
    let language: String
    /// A new one each time the page around the text is drawn again. Only then are the paragraphs that
    /// stay made again, as all of them are in a stack that holds them itself.
    let stamp: RowStamp
    /// Puts the text somewhere at once, without moving it there.
    let set: @MainActor (CGFloat) -> Void
    @ViewBuilder let row: (TranscriptParagraph) -> Row

    var body: some View {
        let shown = layout.rows(of: paragraphs, in: segments, language: language)
        VStack(alignment: .leading, spacing: 0) {
            // As wide as the column the paragraphs are in, which their heights are told for.
            Color.clear
                .frame(height: shown.over)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    if let place = layout.fit(width, set: set) {
                        set(place)
                    }
                }
                .accessibilityHidden(true)
            ForEach(paragraphs[shown.rows]) { paragraph in
                RowSlot(id: paragraph.id, stamp: stamp) { row(paragraph) }
                    .equatable()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if let place = layout.measured(paragraph.id, as: height) {
                            set(place)
                        }
                    }
                    .padding(.bottom, TextLayout.gap)
            }
            Color.clear
                .frame(height: shown.under)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, TextLayout.margin)
        .onDisappear { layout.leave() }
    }
}

/// Stands for one drawing of the page around a transcript's text.
final class RowStamp: Sendable {}

/// One paragraph of the text. The same as the one it takes the place of unless the page around the
/// text was drawn again since: other paragraphs coming and going don't make it again.
private struct RowSlot<Content: View>: View, Equatable {
    let id: TranscriptParagraph.ID
    let stamp: RowStamp
    @ViewBuilder let content: () -> Content

    nonisolated static func == (old: RowSlot, new: RowSlot) -> Bool {
        old.id == new.id && old.stamp === new.stamp
    }

    var body: some View {
        content()
    }
}
