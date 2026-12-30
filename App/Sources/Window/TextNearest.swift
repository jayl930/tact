import DesignSystem
import SwiftUI
import TactCore

/// Tells when someone's menu opens. Apart from the text, which isn't drawn again for it.
struct OpenNameTracker: View {
    let names: OpenName
    let opened: (SpeakerGroup) -> Void

    var body: some View {
        Color.clear.onChange(of: names.group?.main.index) {
            if let group = names.group {
                opened(group)
            }
        }
    }
}

extension TextLayout {
    /// The line to go to when someone's menu opens. Nil when something they say is in sight, or nothing of it
    /// is shown. The row of people covers the top of what is in sight.
    func nearest(to group: SpeakerGroup) -> Int? {
        let top = resting + heights.head
        let end = resting + sight.height
        guard heights.column > 0, top < end else {
            return nil
        }
        let table = heights.table
        return Transcript.nearestLine(of: group, in: heights.paragraphs, sight: top...end, least: Self.seen) { row in
            table.top(of: row)...table.end(of: row)
        }
    }
}
