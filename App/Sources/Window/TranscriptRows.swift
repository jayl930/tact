import DesignSystem
import SwiftUI
import TactCore

/// The transcript list's rows under their headings. Only those near what is in sight are made, in room as
/// tall as the whole list. A lazy stack guesses that length from the rows it has made: the guess changed
/// on the way down, and the scroll bar jumped.
struct TranscriptRows: View {
    let layout: TranscriptLayout
    let viewport: ListViewport
    let lit: Recording.ID?
    /// Where a search was found, for the rows that show it.
    let matches: [Recording.ID: TextMatch]
    let pick: (Recording.ID) -> Void

    var body: some View {
        let heights = layout.heights
        // A list that just got shorter is scrolled back only after this: its end is drawn meanwhile.
        let near = viewport.near
        let start = min(near.lowerBound, heights.total - (near.upperBound - near.lowerBound))
        let slices = heights.slices(from: start, to: near.upperBound)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(slices.map { Part(slice: $0, group: layout.groups[$0.group]) }) { part in
                group(part, heights: heights.groups[part.slice.group])
            }
        }
        .padding(.top, slices.first.map { heights.table.top(of: $0.group) } ?? 0)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: heights.total, alignment: .top)
    }

    private struct Part: Identifiable {
        let slice: GroupSlice
        let group: TranscriptGroup
        var id: TranscriptGroup.ID { group.id }
    }

    private func group(_ part: Part, heights: RowHeights) -> some View {
        let group = part.group
        let rows = part.slice.rows
        return VStack(alignment: .leading, spacing: 0) {
            heading(group, rowsHeight: heights.total - heights.lead)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(group.recordings[rows]) { recording in
                    TranscriptRow(recording: recording, selected: recording.id == lit,
                                  ruled: ruled(recording, in: group, rows: rows),
                                  match: matches[recording.id],
                                  tall: layout.height(of: recording.id)) {
                        pick(recording.id)
                    }
                    // Rows that leave go at once and new ones fade in, so old and new
                    // never sit on top of each other while the list changes.
                    .transition(Motion.rowArrival)
                    // The list keeps a row as it was when it moves under a day's heading, date
                    // and all, unless it is told it is another row.
                    .id(TranscriptRowKey(recording: recording.id, dated: group.rowsShowDate))
                }
            }
            .padding(.top, heights.top(of: rows.lowerBound) - heights.lead)
            .environment(\.rowsShowDate, group.rowsShowDate)
        }
        .frame(height: heights.total, alignment: .top)
        // A group comes and goes as its rows do.
        .transition(Motion.rowArrival)
    }

    /// Whether a row has a line over it: every row but a group's first, the picked one and the one after
    /// it, whose line would run along the highlight.
    private func ruled(_ recording: Recording, in group: TranscriptGroup, rows: Range<Int>) -> Bool {
        guard recording.id != lit, let index = group.recordings[rows].firstIndex(where: { $0.id == recording.id }), index > 0 else {
            return false
        }
        return group.recordings[index - 1].id != lit
    }

    /// A group's heading over its rows, `rowsHeight` of them; an earlier month's says how many it holds.
    private func heading(_ group: TranscriptGroup, rowsHeight: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(group.title(.current)).textRole(.secondary, emphasized: true)
            Spacer()
            if group.showsCount {
                Text(tr("\(group.recordings.count)", "\(group.recordings.count)개"))
                    .textRole(.small)
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .frame(height: TranscriptRow.headingHeight, alignment: .bottom)
        // Stuck at the top, it covers what scrolls under it. In its own place it is clear: a covered
        // heading cut the highlight in two as it slid from one day's row to the next's.
        .background {
            Palette.background.visualEffect { cover, place in
                cover.opacity(place.frame(in: .scrollView).minY < 0.5 ? 1 : 0)
            }
        }
        // Stays at the top while its rows scroll under it, so a row deep in a month still has the month
        // over it, until the last of them pushes it out.
        .visualEffect { heading, place in
            heading.offset(y: min(max(0, -place.frame(in: .scrollView).minY), rowsHeight))
        }
        .zIndex(1)
    }
}

private struct TranscriptRowKey: Hashable {
    let recording: Recording.ID
    let dated: Bool
}

/// The groups of the list and where everything in it is.
struct TranscriptLayout {
    let groups: [TranscriptGroup]
    let heights: GroupHeights
    /// The rows that are taller than `TranscriptRow.height`, for showing where a search was found.
    private let tall: [Recording.ID: CGFloat]

    init(_ groups: [TranscriptGroup], tall: [Recording.ID: CGFloat]) {
        self.groups = groups
        self.tall = tall
        heights = GroupHeights(groups.map { $0.recordings.map { tall[$0.id] ?? TranscriptRow.height } },
                               heading: TranscriptRow.headingHeight, trail: 12)
    }

    func height(of id: Recording.ID) -> CGFloat { tall[id] ?? TranscriptRow.height }

    func place(of id: Recording.ID) -> (row: Int, group: Int)? {
        for (index, group) in groups.enumerated() {
            if let row = group.recordings.firstIndex(where: { $0.id == id }) {
                return (row, index)
            }
        }
        return nil
    }
}

/// What part of the list is on screen, in the list's own coordinates.
@MainActor
@Observable
final class ListViewport {
    /// Kept out of SwiftUI's sight: it changes on every frame of a scroll.
    @ObservationIgnored var visible: CGRect = .zero {
        didSet {
            let first = (visible.minY / Self.step).rounded(.down) * Self.step
            let last = (visible.maxY / Self.step).rounded(.up) * Self.step
            let now = first - Self.margin...max(first, last) + Self.margin
            if visible.height > 0, now != near {
                near = now
            }
        }
    }
    /// The part whose rows are made: what is on screen and some way around it. It moves in steps, so only
    /// some frames of a scroll make rows. Until the list has said its size, a tall window's worth.
    private(set) var near: ClosedRange<CGFloat> = -ListViewport.margin...1_200

    private static let step = TranscriptRow.height * 2
    private static let margin = TranscriptRow.height * 6
}
