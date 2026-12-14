import DesignSystem
import SwiftUI

/// The top of every page and every detail: one band of `Metrics.band`, its content centered in it, so
/// the titles of a list and its detail sit on the same line and nothing moves between pages.
struct HeaderBand<Content: View>: View {
    var inset: CGFloat = Metrics.inset
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.small) {
            content
        }
        .padding(.horizontal, inset)
        .frame(maxWidth: .infinity, minHeight: Metrics.band, maxHeight: Metrics.band, alignment: .leading)
    }
}

/// The one-point line that separates parts of a page.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1)
    }
}

/// A page's title, as plain text.
struct PageTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .textRole(.title)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Transcripts, Meetings and People: a list of `Metrics.list`, a hairline, and the detail beside it.
struct ListDetail<ListColumn: View, Detail: View>: View {
    @ViewBuilder let list: ListColumn
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(width: Metrics.list)
                .frame(maxHeight: .infinity, alignment: .top)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            // One detail on top of the other while the new one fades in.
            ZStack(alignment: .top) {
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// A page of one column: Upload, Folders, Settings, Setup. The title band stays put while the rest
/// scrolls; both start at `Metrics.inset` and the content is at most `Metrics.content` wide.
struct ColumnPage<Trailing: View, Content: View>: View {
    let title: String
    /// One line under the title that stays put with it.
    var subtitle: String?
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                PageTitle(title)
                Spacer(minLength: Space.small)
                trailing
            }
            .frame(maxWidth: Metrics.content + 2 * Metrics.inset, alignment: .leading)
            if let subtitle {
                Text(subtitle)
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: Metrics.content, alignment: .leading)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.top, -Space.small)
                    .padding(.bottom, Space.standard)
            }
            ScrollView {
                content
                    .frame(maxWidth: Metrics.content, alignment: .leading)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, Space.xlarge)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension ColumnPage where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = EmptyView()
        self.content = content()
    }
}

/// What a list or a page shows when it has nothing yet: once, in the middle of the space it has.
struct EmptyState<Action: View>: View {
    let title: String
    let note: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: Space.small) {
            Text(title).textRole(.section)
            Text(note)
                .textRole(.secondary)
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            action
                .padding(.top, Space.small)
        }
        .padding(.horizontal, Metrics.inset)
        .padding(.bottom, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyState where Action == EmptyView {
    init(title: String, note: String) {
        self.title = title
        self.note = note
        self.action = EmptyView()
    }
}

/// The row picked after the picked one is deleted: the one that moved into its place, or the last one.
/// Nil while the picked one is still there.
func rowAfterDeleting<ID: Hashable>(_ picked: ID?, from old: [ID], to new: [ID]) -> ID? {
    guard let picked, !new.contains(picked), let index = old.firstIndex(of: picked) else {
        return nil
    }
    return old[index...].first { new.contains($0) } ?? new.last
}

/// The row above or below the picked one, for ↑ and ↓; it stays put at either end.
func rowBeside<ID: Hashable>(_ picked: ID?, in ids: [ID], _ command: Navigation.Command) -> ID? {
    guard let picked, let index = ids.firstIndex(of: picked) else {
        return ids.first
    }
    let next = command == .previous ? index - 1 : index + 1
    return ids.indices.contains(next) ? ids[next] : picked
}
