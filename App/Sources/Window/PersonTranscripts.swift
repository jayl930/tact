import DesignSystem
import SwiftUI
import TactCore

/// A person's last few transcripts: the ones they were expected at or were heard in, newest first.
/// "All" opens Transcripts filtered to them.
struct PersonTranscripts: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    let person: Person

    private static let shown = 5

    var body: some View {
        let filter = TranscriptFilter(personIDs: [person.id])
        let theirs = library.recordings.filter(filter.matches).sorted { $0.startedAt > $1.startedAt }
        if !theirs.isEmpty {
            DetailSection(title: Page.transcripts.title, detail: AppLanguage.transcripts(theirs.count)) {
                VStack(spacing: 0) {
                    ForEach(theirs.prefix(Self.shown)) { recording in
                        HoverRow(radius: Radius.control, selected: false) {
                            navigation.open(transcript: recording.id)
                        } content: {
                            HStack(spacing: Space.medium) {
                                Text(recording.title).textRole(.secondary).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: Space.small)
                                Text(AppLanguage.current.date(recording.startedAt))
                                    .textRole(.small)
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.secondary)
                            }
                            .padding(.horizontal, Space.small)
                            .frame(height: Metrics.row)
                        }
                        .padding(.horizontal, -Space.small)
                    }
                }
            } accessory: {
                if theirs.count > Self.shown {
                    ActionButton(tr("All", "모두 보기"), kind: .quiet) {
                        navigation.filter = filter
                        navigation.transcript = nil
                        navigation.page = .transcripts
                    }
                }
            }
        }
    }
}
