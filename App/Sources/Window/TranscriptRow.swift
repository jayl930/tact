import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Two lines: the title with the length at its end, then when it started. A status takes the place of
/// both while it matters.
struct TranscriptRow: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Summarizer.self) private var summarizer
    @Environment(RecorderController.self) private var recorder
    let recording: Recording
    let selected: Bool
    /// A hairline over the row, between it and the one above.
    var ruled = false
    /// Under no heading at all, the row says its whole day: "어제", "12월 15일 (화)".
    var fullDate = false
    /// Under a heading that is no one day, the row says its day.
    @Environment(\.rowsShowDate) private var dated
    /// Where a search was found in it: how often, and a line that says it.
    var match: TextMatch?
    /// How tall the row is: `height`, or `height(showing:)` with a match.
    var tall = Self.height
    /// At the end instead of its length: which of its files the row is.
    var trailing: String?
    let pick: () -> Void

    /// Two lines with room around them: a long list is read by its titles.
    static let height: CGFloat = 52
    /// A group's heading over the rows ("어제", "11월"), which stays at the top as they scroll.
    static let headingHeight: CGFloat = 36

    /// How tall a row is that shows where a search was found in it: `height`, and that line on one or two
    /// lines. Told from the text, so the list is as long as it will be before its rows are drawn.
    nonisolated static func height(showing match: TextMatch, in room: CGFloat) -> CGFloat {
        let line = match.before + match.found + match.after
        // Not even the narrowest letters get this many on one line.
        guard line.utf16.count <= 100 else {
            return foundHeight + foundLine
        }
        let font = NSFont.systemFont(ofSize: TextRole.small.size)
        let width = (line as NSString).size(withAttributes: [.font: font]).width
        return width > room ? foundHeight + foundLine : foundHeight
    }

    /// How wide a row's text can be. A scroll bar that always shows takes its part of the list.
    static var textRoom: CGFloat {
        let bar = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return Metrics.list - 2 * (Metrics.listInset - 8) - 2 * 10 - bar
    }

    /// A row with one line of what was found, and what a second line adds.
    nonisolated private static let foundHeight: CGFloat = 68
    nonisolated private static let foundLine: CGFloat = 14

    /// Failed, or done with an error to show: the file wasn't saved, or transcribing again failed.
    private var failed: Bool {
        recording.status == .failed || recording.lastError != nil && recording.status == .done
    }

    var body: some View {
        let status = recording.statusText(queue, paused: recorder.isPaused)
        HoverRow(radius: 7, selected: selected, action: pick) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    RowName(recording.title, picked: selected)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if status == nil, recording.end != nil {
                        Text(trailing ?? AppLanguage.current.length(recording.duration))
                            .textRole(.secondary)
                            .monospacedDigit()
                            .foregroundStyle(Palette.secondary)
                            .fixedSize()
                    }
                }
                Text(status ?? summarizing ?? when)
                    .textRole(.secondary)
                    .monospacedDigit()
                    .foregroundStyle(failed ? Palette.failed : Palette.secondary)
                    .lineLimit(1)
                if let match {
                    Text(Self.snippet(match))
                        .textRole(.small)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: tall)
        }
        // The list draws the line (`rowRules()`), under its highlight.
        .anchorPreference(key: RowRules.self, value: .bounds) { ruled ? [RowRule(id: recording.id, bounds: $0)] : [] }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// While its summary is made, the row says so: it may be asked from another transcript's page.
    private var summarizing: String? {
        if case .making = summarizer.states[recording.id] {
            return tr("Summarizing", "요약 중")
        }
        return nil
    }

    /// The line that says what was searched, with those words marked.
    static func snippet(_ match: TextMatch) -> AttributedString {
        var found = AttributedString(match.found)
        found.swiftUI.backgroundColor = Palette.found
        var line = AttributedString(match.before) + found + AttributedString(match.after)
        line.swiftUI.foregroundColor = Palette.text
        return line
    }

    /// "오전 10:00" under a day's heading, "11일 금요일 오전 10:00" under a month's. The length is on
    /// the line above, so the end isn't said: it would only repeat it.
    private var when: String {
        let app = AppLanguage.current
        let day = fullDate ? app.day(recording.startedAt) : dated ? app.dayOfMonth(recording.startedAt) : nil
        let start = [day, app.clock(recording.startedAt)].compactMap(\.self).joined(separator: " ")
        guard let match else {
            return start
        }
        return "\(start) · \(tr(match.count == 1 ? "1 match" : "\(match.count) matches", "\(match.count)곳"))"
    }
}

extension EnvironmentValues {
    @Entry var rowsShowDate = false
}

/// Where a line goes between two transcript rows: over the row it belongs to.
struct RowRule {
    let id: Recording.ID
    let bounds: Anchor<CGRect>
}

struct RowRules: PreferenceKey {
    static var defaultValue: [RowRule] { [] }

    static func reduce(value: inout [RowRule], nextValue: () -> [RowRule]) {
        value += nextValue()
    }
}

extension View {
    /// Draws the lines the `TranscriptRow`s inside ask for, behind everything else this view draws
    /// behind them: put it after `selectionHost`, and the sliding highlight passes over the lines
    /// rather than under them.
    func rowRules() -> some View {
        backgroundPreferenceValue(RowRules.self) { rules in
            GeometryReader { proxy in
                ForEach(rules, id: \.id) { rule in
                    let frame = proxy[rule.bounds]
                    Hairline()
                        .frame(width: max(0, frame.width - 20))
                        .offset(x: frame.minX + 10, y: frame.minY - 0.5)
                }
            }
        }
    }
}

/// Which rows have a line over them: every row but a group's first, the picked one and the one after it,
/// whose line would run along the highlight.
struct RowLines {
    private var bare: Set<Recording.ID> = []

    init(_ groups: [TranscriptGroup], lit: Recording.ID?) {
        for group in groups {
            if let first = group.recordings.first {
                bare.insert(first.id)
            }
            if let lit, let index = group.recordings.firstIndex(where: { $0.id == lit }) {
                bare.insert(lit)
                if index + 1 < group.recordings.count {
                    bare.insert(group.recordings[index + 1].id)
                }
            }
        }
    }

    func ruled(_ id: Recording.ID) -> Bool {
        !bare.contains(id)
    }
}

/// What part of the list is on screen, in the list's own coordinates. Kept out of SwiftUI's sight: it
/// changes on every frame of a scroll, which must not redraw the page.
@MainActor
final class ListViewport {
    var visible: CGRect = .zero
}
