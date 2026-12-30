import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// The people of a transcript, in a row over the top of its text. A click on one opens their menu. The row
/// folds away while the text is read (`PeopleFold`), but not while a menu hangs from it, nor while only one
/// person's words are shown: it says why the rest is missing.
struct PeopleRow: View {
    @Environment(Library.self) private var library
    let recording: Recording
    let result: MeetingResult
    /// The one whose words are shown alone.
    let picked: SpeakerGroup?
    let canEdit: Bool
    let fold: PeopleFold
    /// Whose menu is open.
    let names: OpenName
    /// Nil shows everything again.
    let pick: (Int?) -> Void
    /// How tall the row is, which the text makes room for.
    let measured: (CGFloat) -> Void
    @State private var height = PeopleRow.usual

    /// The row's height with its chips on one line: the chips, the room under them and the line.
    static let usual: CGFloat = Metrics.smallControl + Space.medium + 1

    /// How the row folds is asked for only when it may fold, so with someone picked it isn't drawn again for it.
    private var away: Bool { picked == nil && names.group == nil && fold.folded }

    var body: some View {
        let away = away
        VStack(spacing: 0) {
            chips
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
        .offset(y: away ? -height - RowClip.over : 0)
        .animation(Motion.expand, value: away)
        .allowsHitTesting(!away)
        .onChange(of: canEdit) {
            // The transcript is about to be replaced.
            names.close()
        }
        // The summary took the text's place: the menu isn't open again when the text comes back.
        .onDisappear { names.close() }
    }

    /// One line; more than fit are counted in "+2".
    private var chips: some View {
        let groups = result.groups
        let picked = self.picked?.main.index
        return OneLineChips(items: groups.map(\.main.index), keeping: picked, open: names.group?.main.index, left: names.close) { index, measuring in
            if let group = groups.first(where: { $0.main.index == index }) {
                let open = !measuring && names.group?.main.index == index
                SpeakerChip(
                    person: group.personID.flatMap(library.person),
                    name: TranscriptRenderer.label(for: group.main, in: result, names: library.names, language: .current),
                    number: TranscriptRenderer.number(of: group.main, in: result, names: library.names),
                    talkTime: group.talkTime,
                    open: open,
                    picked: index == picked,
                    dimmed: picked != nil && index != picked,
                    action: { open ? names.close() : names.open(group) },
                    clear: { pick(nil) }
                )
                .disabled(!canEdit)
                .tactMenu(isPresented: Binding { open } set: { _ in names.close() }, width: SpeakerMenu.width,
                          room: SpeakerMenu.room) { height in
                    SpeakerMenu(recording: recording, result: result, group: group, height: height, picked: index == picked) {
                        pick(index == picked ? nil : index)
                    }
                    .id(index)
                }
            }
        }
    }
}

/// Clips the text and the row over it, a little above their top: the chips start right there, and the ring of
/// one whose menu is open goes round it.
struct RowClip: Shape {
    static let over: CGFloat = Space.tight

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - Self.over, width: rect.width, height: rect.height + Self.over))
    }
}
