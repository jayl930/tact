import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// The people of a transcript, in a row over the top of its text: whose words to see. A click on one leaves
/// only what they say, and at the end of the row is what can be done with them. The row folds away while
/// the text is read (`PeopleFold`), but not while someone is picked: it says why the rest is missing.
struct PeopleRow: View {
    @Environment(Library.self) private var library
    let recording: Recording
    let result: MeetingResult
    /// The one whose words are shown alone.
    let picked: SpeakerGroup?
    let canEdit: Bool
    let fold: PeopleFold
    /// Nil shows everything again.
    let pick: (Int?) -> Void
    /// How tall the row is, which the text makes room for.
    let measured: (CGFloat) -> Void
    /// The menu that says who the picked one is.
    @State private var choosing = false
    @State private var height = PeopleRow.usual

    /// The row's height with its chips on one line: the chips, the room under them and the line.
    static let usual: CGFloat = Metrics.smallControl + Space.medium + 1

    /// How the row folds is asked for only when it may fold, so with someone picked it isn't drawn again for it.
    private var away: Bool { picked == nil && !choosing && fold.folded }

    var body: some View {
        let away = away
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: Space.medium) {
                chips
                if let picked {
                    actions(for: picked)
                }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.bottom, Space.medium)
            Hairline()
        }
        // With no shape given it takes the window's, whose round corners leave the header's line showing.
        .background(Palette.background, in: Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall in
            height = tall
            measured(tall)
        }
        .offset(y: away ? -height : 0)
        .animation(Motion.expand, value: away)
        .allowsHitTesting(!away)
        .onChange(of: canEdit) {
            // The transcript is about to be replaced.
            choosing = false
        }
        .onChange(of: picked == nil) { choosing = false }
    }

    /// One line; more than fit are counted in "+2".
    private var chips: some View {
        let groups = result.groups
        let picked = self.picked?.main.index
        return OneLineChips(items: groups.map(\.main.index), keeping: picked) { index, _ in
            if let group = groups.first(where: { $0.main.index == index }) {
                SpeakerChip(
                    person: group.personID.flatMap(library.person),
                    name: TranscriptRenderer.label(for: group.main, in: result, names: library.names, language: .current),
                    number: TranscriptRenderer.number(of: group.main, in: result, names: library.names),
                    talkTime: group.talkTime,
                    picked: index == picked,
                    dimmed: picked != nil && index != picked
                ) {
                    pick(index == picked ? nil : index)
                }
            }
        }
    }

    private func actions(for group: SpeakerGroup) -> some View {
        let person = group.personID.flatMap(library.person)
        return HStack(spacing: Space.tight) {
            if let person, !recording.audioDeleted {
                LearnButton(recording: recording, result: result, group: group, person: person.id)
            }
            ActionButton(person == nil ? tr("Choose person", "참여자 선택") : tr("Change", "변경"),
                         systemImage: person == nil ? nil : "pencil", kind: .quiet, size: Metrics.smallControl) {
                choosing.toggle()
            }
            .tactMenu(isPresented: $choosing, width: SpeakerMenu.width, trailing: true, room: SpeakerMenu.room) { height in
                SpeakerMenu(recording: recording, result: result, group: group, height: height)
                    .id(group.main.index)
            }
        }
        .fixedSize()
        .disabled(!canEdit)
    }
}

/// "Learn voice" for the one picked in the row.
private struct LearnButton: View {
    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    let recording: Recording
    let result: MeetingResult
    let group: SpeakerGroup
    let person: Person.ID
    @State private var tries = LearnTries()

    var body: some View {
        let learning = SpeakerLearning(group, as: person, in: recording, result: result, library: library, teacher: teacher, tries: tries)
        ActionButton(learning.title, systemImage: learning.symbol, kind: .quiet, size: Metrics.smallControl) {
            learning.learn(from: recording, teacher: teacher, tries: tries)
        }
        .disabled(learning.muted)
        .help(SpeakerLearning.help)
    }
}
