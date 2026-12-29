import DesignSystem
import SwiftUI
import TactCore

/// The shown meeting's card with the edges of the ones beside it, over the popover's whole width. The
/// cards lie in one row, which moves by a card and a gap: name, people and settings travel together.
/// Before a recording "New meeting" is not in the row: its card fades in where the shown one lies.
struct MeetingStrip: View {
    /// From one card to the next: 6 pt lie between them, so 10 pt of a neighbour show at each edge.
    static let step = MeetingFace.width + 6

    @Environment(PopoverModel.self) private var model
    /// What the card in the middle says: the meeting being recorded, or the one Record would start.
    let shown: LaunchDraft
    /// Everything but the name and the people is out of sight, for a recording.
    let faded: Bool
    let folded: Bool
    let recording: Bool
    /// The thin arrows over the neighbours' edges.
    var hasArrows = true
    /// The edge the pointer is nearer to, while it is over the cards.
    @State private var near: HorizontalEdge?

    var body: some View {
        ZStack(alignment: .topLeading) {
            row
            if model.showsNewOver {
                MeetingFace(meeting: nil, draft: shown, shape: shape, faded: faded, locked: locked)
                    .transition(Motion.dissolve)
            }
        }
        .frame(width: PopoverRoot.width, height: shape.height, alignment: .top)
        .overlay(alignment: .leading) { arrow(.leading) }
        .overlay(alignment: .trailing) { arrow(.trailing) }
        .contentShape(Rectangle())
        // Before the buttons in the cards, so the end of a drag is no click on one of them.
        .highPriorityGesture(dragging, including: model.canMove ? .all : .subviews)
        .onContinuousHover { phase in follow(phase) }
        // No exit is reported when the popover closes under the pointer.
        .onChange(of: model.isOpen) { near = nil }
        .allowsHitTesting(!locked)
        // Past the popover's padding, to its edges, which cut the neighbours off.
        .padding(.horizontal, (MeetingFace.width - PopoverRoot.width) / 2)
    }

    private var shape: CardShape { model.pickerShown ? .picking : resting }

    /// Without the people picker.
    private var resting: CardShape { folded ? .folded : .settings }

    /// Nothing can be changed. A recording's own cards can, once they have folded and until Stop.
    private var locked: Bool {
        if case .recording = model.role {
            return !folded || model.isLocked
        }
        return faded || recording
    }

    private var row: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.cardPlaces, id: \.self) { place in
                let meeting = model.savedMeeting(at: place)
                if meeting != nil || model.hasNewCard {
                    card(meeting, at: place)
                }
            }
        }
        .frame(width: MeetingFace.width, alignment: .topLeading)
        .modifier(RowPlace())
    }

    private func card(_ meeting: Meeting?, at place: Int) -> some View {
        let middle = place == model.loop.place
        let mine = middle && !model.showsNewOver
        return MeetingFace(
            meeting: meeting,
            draft: mine ? shown : model.launchDraft(of: meeting),
            // Only the shown card opens: a neighbour would open its own picker.
            shape: mine ? shape : resting,
            faded: faded,
            // A name that was being typed is left with its card.
            locked: locked || !mine
        )
        .opacity(strength(middle: middle))
        // "New meeting" hides the neighbours, but as the card of a recording it lies between them: they
        // come as it starts and go as it ends.
        .animation(Motion.fade, value: !middle && model.isNew)
        .allowsHitTesting(mine)
        .accessibilityHidden(!mine)
        .offset(x: CGFloat(place) * Self.step)
        // Cards join and leave the row where nobody sees it.
        .transition(.identity)
    }

    private func strength(middle: Bool) -> Double {
        if model.isNew {
            return 0
        }
        if middle {
            return model.newLiesOver ? 0 : 1
        }
        return model.pickerShown ? 0 : 0.5
    }

    // MARK: Pointer

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { model.drag(to: $0.translation.width) }
            .onEnded { model.drop(at: $0.translation.width) }
    }

    private func follow(_ phase: HoverPhase) {
        let side: HorizontalEdge? = switch phase {
        case .active(let point): point.x < PopoverRoot.width / 2 ? .leading : .trailing
        case .ended: nil
        }
        if side != near {
            near = side
        }
    }

    private func arrow(_ edge: HorizontalEdge) -> some View {
        let usable = model.canMove && !locked && hasArrows
        return EdgeArrow(edge: edge, shown: usable && near == edge, moving: model.isMoving) {
            model.move(by: edge == .leading ? -1 : 1)
        }
        .allowsHitTesting(usable)
    }
}

/// Where the row of cards is. It reads the drag itself, so the cards aren't made anew under the pointer.
private struct RowPlace: ViewModifier {
    @Environment(PopoverModel.self) private var model

    func body(content: Content) -> some View {
        content.offset(x: model.dragged - CGFloat(model.loop.place) * MeetingStrip.step)
    }
}

/// The way to the next meeting for a mouse: a thin arrow over the edge of the neighbour's card, only while
/// the pointer is on that half of the cards. It steps aside as soon as the cards move, however they were
/// moved, and comes back once they rest: standing still, it lay under the card passing by.
private struct EdgeArrow: View {
    let edge: HorizontalEdge
    let shown: Bool
    let moving: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let back = edge == .leading
        let label = back ? tr("Previous meeting", "이전 회의") : tr("Next meeting", "다음 회의")
        Button(action: action) {
            ArrowLine(edge: edge)
                .stroke(Palette.text, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                .frame(width: 4.5, height: 15)
                .opacity(strength)
                .offset(x: moving ? (back ? -3 : 3) : 0)
                .animation(Motion.hovering(hovering), value: hovering)
                .animation(Motion.hovering(shown), value: shown)
                .animation(moving ? Motion.aside : Motion.hover, value: moving)
                // In the middle of the 10 pt of the neighbour's card.
                .frame(width: 10)
                .frame(width: 18, alignment: back ? .leading : .trailing)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        // VoiceOver has the same as actions of the card.
        .accessibilityHidden(true)
    }

    private var strength: Double {
        if !shown || moving {
            return 0
        }
        return hovering ? 0.6 : 0.3
    }
}

/// An open angle that points to `edge`, its line inside the frame.
private struct ArrowLine: Shape {
    let edge: HorizontalEdge

    func path(in rect: CGRect) -> Path {
        let inside = rect.insetBy(dx: 1, dy: 1)
        let tip = edge == .leading ? inside.minX : inside.maxX
        let ends = edge == .leading ? inside.maxX : inside.minX
        return Path { path in
            path.move(to: CGPoint(x: ends, y: inside.minY))
            path.addLine(to: CGPoint(x: tip, y: inside.midY))
            path.addLine(to: CGPoint(x: ends, y: inside.maxY))
        }
    }
}
