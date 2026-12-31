import QuartzCore
import SwiftUI

/// Every movement in the window, by what it is for. Short, most of them 0.12 to 0.35 s, and the same
/// kind of change always moves the same way. With Reduce Motion on, things only fade: nothing slides,
/// grows or moves.
///
/// How long each one takes and its curve are in the timing table, `Motion.Timing`, and the times Tact
/// waits are in `Motion.Wait`. Each is played at this run's speed, `Motion.Playback.speed`. A name that
/// gives `Animation?` is a movement: with Reduce Motion it gives none, and what would have moved is in
/// its new place at once.
public enum Motion {
    /// The pointer enters anything: quick.
    public static var hover: Animation { Timing.hover.animation }
    /// The pointer leaves: a little softer, so a pointer sweeping a list leaves a calm trail.
    public static var unhover: Animation { Timing.unhover.animation }
    /// `hover` coming in, `unhover` going out.
    public static func hovering(_ on: Bool) -> Animation { on ? hover : unhover }
    /// Another page from the sidebar, or the next card of the setup guide: the new one arrives
    /// (`arrival`). It does not rise: every page's header sits in the same band, and a header that moves
    /// reads as a jump.
    public static var page: Animation { Timing.page.animation }
    /// The window opening up after the setup guide: the sidebar lights and the first page fades in.
    public static var unlock: Animation { Timing.unlock.animation }
    /// A picked row's background moving to the next one picked, in the sidebar and the lists. The
    /// detail beside a list changes at once: a fade there made a big detail draw again on every frame.
    public static var selection: Animation { Timing.selection.animation }
    /// When `selection` has surely come to rest: a spring settles a little after its time, and after
    /// twice as long what is left of its way is far under a pixel.
    static var selectionSettles: TimeInterval { Timing.selection.playedSeconds * 2 }
    /// A segmented control's thumb moving to the choice. Quicker than a list's highlight: the list's
    /// spring took 21 frames here, most of it a slow settle on a short way.
    public static var segment: Animation { Timing.segment.animation }
    /// A view that slides in over the page, like Teach voices, and the page coming back.
    public static var push: Animation { Timing.push.animation }
    /// One part of a line swapping for another, like a name's buttons for its field, a status word for
    /// the next, or a fill or color that changes with a state.
    public static var swap: Animation { Timing.swap.animation }
    /// A switch's thumb crossing to the other side, while its color changes by `swap`.
    @MainActor public static var toggle: Animation? { Timing.toggle.movement }
    /// A list's rows: one joins or leaves, the list is narrowed by search or a filter, a name field
    /// opens as a new row, and the list scrolls to a row in the same movement. A curve, not a spring:
    /// a spring of the same length settled longer and dropped more frames while typing in search.
    /// With Reduce Motion there is none: the rows are in their new places at once.
    @MainActor public static var row: Animation? { Timing.row.movement }
    /// A part of a page opening or closing in place, like a delete question, a picker or the rest of
    /// a text: what is under it makes room. With Reduce Motion there is none: everything is in its new
    /// place at once, and what opened fades in on its own (`reveal`).
    @MainActor public static var expand: Animation? { Timing.expand.movement }
    /// A list's rows making room for the one being dragged, and settling when it is dropped. Quicker
    /// than `row`, to keep up with the pointer.
    @MainActor public static var drag: Animation? { Timing.drag.movement }
    /// Something that turns to the next of a few, round and round: a setting on the popover's card, when
    /// transcription starts.
    public static var cycle: Animation { Timing.cycle.animation }
    /// The time `cycle` is given, for code that keeps one turn apart from the next, like two swipes in
    /// the popover.
    public static var cycleSeconds: TimeInterval { Timing.cycle.playedSeconds }
    /// The popover's cards going on to the next meeting, or back to their place after a short drag, and
    /// its + turning into a ×. It is `cycle`, but the whole card moves: with Reduce Motion there is none,
    /// and the next card is in place at once.
    @MainActor public static var cards: Animation? { Playback.isReduced ? nil : cycle }
    /// The arrow at the popover's edge making way as the cards start to move: it fades and steps outward,
    /// gone before a card's edge passes under it. It comes back like anything under the pointer (`hover`).
    @MainActor public static var aside: Animation? { Timing.aside.movement }
    /// Scrolling to a place Tact picked: the line being played, a search match.
    @MainActor public static var scroll: Animation? { Timing.scroll.movement }
    /// How long `scroll` plays: a list that was sent somewhere is on its way for that long (`ScrollCourse`).
    public static var scrollSeconds: TimeInterval { Timing.scroll.playedSeconds }
    /// A whole state of a page or box swapped for another (Upload before and after a file), and a
    /// part dimmed while another is looked at. In the live text, a speaker's number turning into their name.
    public static var fade: Animation { Timing.fade.animation }
    /// Pausing and resuming a recording: the bars settle, the timer dims.
    public static var pause: Animation { Timing.pause.animation }
    /// A press: the fill deepens and the control dips at once, then eases back.
    public static func press(_ down: Bool) -> Animation { (down ? Timing.pressDown : Timing.pressUp).animation }
    /// A progress bar moving on. Never back: a new task starts it at 0 at once.
    public static var progress: Animation { Timing.progress.animation }
    /// A file held over the Upload page lifting the card.
    @MainActor public static var lift: Animation? { Timing.lift.movement }
    /// A menu opening, and closing a little slower, like the system's.
    public static var menuIn: Animation { Timing.menuIn.animation }
    public static var menuOut: Animation { Timing.menuOut.animation }
    /// How long `menuOut` takes, for a fade done outside SwiftUI, like the popover's panel.
    public static var menuOutSeconds: TimeInterval { Timing.menuOut.playedSeconds }
    /// `menuOut`'s curve for that fade, as Core Animation takes it.
    public static var menuOutCurve: CAMediaTimingFunction? { Timing.menuOut.curve.mediaTimingFunction }
    /// A filter chip coming in.
    public static var chip: Animation { Timing.chip.animation }
    /// Anything opening or closing in the popover, and the popover's own height with it.
    @MainActor public static var fold: Animation? { Timing.fold.movement }
    /// What a card held fading out while the card folds to the size of what takes its place.
    public static var tradeOut: Animation { Timing.tradeOut.animation }
    /// What takes its place fading in, a moment later, when the other is nearly gone.
    public static var tradeIn: Animation { Timing.tradeIn.animation }
    /// How long `fold` takes, for code that waits until the popover has its new height.
    public static var foldSeconds: TimeInterval { Timing.fold.playedSeconds }
    /// People picked in the popover's grid moving to the front. It bounces a little, like `pillIn`.
    @MainActor public static var reorder: Animation? { Timing.reorder.movement }
    /// How long work may take before a spinner shows. Real time: a slow run does not stretch it.
    public static var spinnerDelay: Duration { Wait.spinnerDelay.duration }
    /// The line that moves while Tact waits for an answer it can't measure. The one motion that repeats.
    public static var waiting: Animation { Timing.waiting.animation }
    /// How long one way of `waiting` takes, for a wait that is drawn by the clock: the wave through the bars
    /// of voice typing's pill.
    public static var waitingSeconds: TimeInterval { Timing.waiting.playedSeconds }
    /// The live text's drawer sliding out of the screen's edge and back into it, its handle and its panel
    /// as one piece, and the handle going to the edge it was dropped near.
    @MainActor public static var drawer: Animation? { Timing.drawer.movement }
    /// How long `drawer` takes and its curve, for the panel around it, which AppKit moves.
    public static var drawerSeconds: TimeInterval { Timing.drawer.playedSeconds }
    public static var drawerCurve: CAMediaTimingFunction? { Timing.drawer.curve.mediaTimingFunction }
    /// The drawer's panel fading in as it starts to slide out, and fading once it is nearly back in. With
    /// Reduce Motion the panel only fades, in and out by `drawerIn`.
    public static var drawerIn: Animation { Timing.drawerIn.animation }
    public static var drawerOut: Animation { Timing.drawerOut.animation }
    public static var drawerInSeconds: TimeInterval { Timing.drawerIn.playedSeconds }
    /// The drawer's handle growing under the pointer.
    @MainActor public static var grip: Animation? { Timing.grip.movement }
    /// Live text rolling up for a new line.
    @MainActor public static var roll: Animation? { Timing.roll.movement }
    /// How long `roll` takes: until then the text isn't where it goes yet.
    public static var rollSeconds: TimeInterval { Timing.roll.playedSeconds }
    /// A line of live text coming in, and stepping back once another is the newest.
    public static var line: Animation { Timing.line.animation }
    /// Voice typing's pill coming up at the bottom of the screen: a dot that grows to its size.
    @MainActor public static var pillIn: Animation? { Timing.pillIn.movement }
    /// The pill fading in as it starts to grow. With Reduce Motion that is all there is of its coming.
    public static var pillShow: Animation { Timing.pillShow.animation }
    /// The pill taking the size of what it shows next.
    @MainActor public static var pillSize: Animation? { Timing.pillSize.movement }
    /// The pill going: it fades and closes to a dot's width. Always a fade, so with Reduce Motion the view
    /// keeps its width.
    public static var pillOut: Animation { Timing.pillOut.animation }
    /// How long `pillOut` takes: after that its panel goes off the screen.
    public static var pillOutSeconds: TimeInterval { Timing.pillOut.playedSeconds }
    /// How long someone talks without new text before three dots say that it is on its way. Real time.
    public static var quiet: Duration { Wait.quiet.duration }
    /// How long "Saved" stays after a change is saved.
    public static var savedFor: Duration { Wait.savedFor.duration }
}

/// How something comes and goes, by what it is. Asked for on the main actor, where views are drawn,
/// because most of them ask whether motion is reduced.
///
/// `arrival`, `rowArrival`, `reveal`, `revealIn` and `dropdown` have no timing of their own: the change
/// around them plays them (`animation(_:value:)` or `withAnimation`), and in a change that is not
/// animated they are simply there. `menu`, `chipArrival`, `trade` and `pillPart` bring their own and play in
/// any change, and so do `reveal` and `revealIn` with Reduce Motion, when nothing around them is animated.
///
/// Something that fades or slides in when its view appears, with nothing changing around it, is not
/// one of these: `fadesIn()` and `PageArrival` play it themselves.
@MainActor
extension Motion {
    /// Something new in place of something else: it fades in where it is, and what it replaces is gone
    /// at once, so the two never show together. A page, a card of the setup guide, a block that takes
    /// another's place. Played by the change around it, like `page`.
    ///
    /// What leaves is gone at once only if nothing in it animates in that same update. If something
    /// does, all of it stays on screen until that has ended, over the new one. A view that can change
    /// as it leaves is told to hold still from then on (`stillOnceReplaced`), as the window's pages are.
    public static var arrival: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .identity)
    }

    /// A row joining a list: it fades in where it is, and a row that leaves is gone at once, so old
    /// and new rows never lie on each other. Played by `row`. It must never get a timing of its own:
    /// a list swapped for another, by a new search or filter, takes the animation off that change so
    /// the rows are simply there, and a transition with its own timing would play all the same.
    public static var rowArrival: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .identity)
    }

    /// Something that fades in when it comes and fades out when it goes, where it is: a panel over the
    /// page, or one state of a page in place of another, like Upload before and after a file. Not for
    /// a row or a line that takes another's place, where the two would show through each other: that
    /// one arrives (`arrival`). Played by the change around it.
    public static var dissolve: AnyTransition { .opacity }

    /// Something opening in place: it fades in while the space for it opens (`expand`, or `row` for a
    /// row of a list), and out as it closes. With Reduce Motion nothing around it is animated, so it
    /// fades in on its own, and it is gone at once: still fading, it would lie over what moved into
    /// its place.
    public static var reveal: AnyTransition {
        guard Playback.isReduced else {
            return .opacity
        }
        let fadeIn = AnyTransition.opacity.animation(Timing.expand.animation)
        return .asymmetric(insertion: fadeIn, removal: .identity)
    }

    /// `reveal` on the way in, for something that has to be gone at once when it closes: what is
    /// under it moves up in that frame, and still fading it would lie over that.
    public static var revealIn: AnyTransition {
        .asymmetric(insertion: reveal, removal: .identity)
    }

    /// Something that takes the place of what a card holds, like the people picker in the popover's card,
    /// while the card folds to its size: in by `tradeIn`, out by `tradeOut`, whatever plays the fold.
    public static var trade: AnyTransition {
        .asymmetric(insertion: AnyTransition.opacity.animation(tradeIn), removal: AnyTransition.opacity.animation(tradeOut))
    }

    /// A list that drops from a field, like the search suggestions: it opens from 98 % at full strength,
    /// never see-through over the rows behind it, and goes at once. Played by `menuIn`. With Reduce
    /// Motion it does not grow: it is there at once, because a fade would let the rows show through.
    public static var dropdown: AnyTransition {
        Playback.isReduced ? .identity : .asymmetric(insertion: .scale(scale: 0.98, anchor: .top), removal: .identity)
    }

    /// A menu: fades in from 98 % (`menuIn`), fades out (`menuOut`). With Reduce Motion it only fades.
    public static func menu(anchor: UnitPoint) -> AnyTransition {
        let appear: AnyTransition = Playback.isReduced ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: anchor))
        return .asymmetric(insertion: appear.animation(menuIn), removal: AnyTransition.opacity.animation(menuOut))
    }

    /// A filter chip joining the ones already there: fades in from 90 % (`chip`), and goes at once,
    /// like a list's rows: the list it narrowed changes in that frame, and a chip still fading sat over
    /// the rows moving up under it. With Reduce Motion it only fades in.
    public static var chipArrival: AnyTransition {
        let appear = Playback.isReduced ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.9))
        return .asymmetric(insertion: appear.animation(chip), removal: .identity)
    }

    /// What is in voice typing's pill, its bars, buttons or text: it fades in and out where it is, whatever
    /// plays the pill's size (`pillSize`). With Reduce Motion the pill has its new size at once, so what leaves is
    /// gone at once too: still fading, a note would lie cut off over the bars.
    public static var pillPart: AnyTransition {
        let fade = AnyTransition.opacity.animation(Timing.pillPart.animation)
        return Playback.isReduced ? .asymmetric(insertion: fade, removal: .identity) : fade
    }
}

extension View {
    /// A symbol that turns into another when `value` changes, like play into pause or a waveform into
    /// a check: the old one shrinks and blurs away as the new one grows in (the system's Replace), instead
    /// of cutting from one to the other in a frame. With Reduce Motion the two only cross-fade.
    public func symbolSwap(_ value: some Equatable) -> some View {
        modifier(SymbolSwap(value: value))
    }
}

extension View {
    /// A number that changes on its own, like a percentage: its digits roll to the next instead of
    /// cutting. For a number in `.monospacedDigit()` text, so nothing beside it moves.
    public func numberRoll(_ value: Int) -> some View {
        contentTransition(.numericText(value: Double(value)))
            .animation(Motion.swap, value: value)
    }
}

private struct SymbolSwap<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.reducesMotion) private var reduced

    func body(content: Content) -> some View {
        // The system's Replace takes about 0.45 s on its own; 1.8 times as fast is the 0.25 s of an icon
        // swap. It has its own speed, so a slower run slows it here.
        let speed = 1.8 * Motion.Playback.speed
        return content
            .contentTransition(reduced ? .opacity : .symbolEffect(.replace, options: .speed(speed)))
            .animation(Motion.swap, value: value)
    }
}

/// A picked row's background, which moves from row to row (`Motion.selection`) in a list that
/// `selectionHost` marks. Without one, or with Reduce Motion on, it is drawn in the row itself.
///
/// In a host the row only says where it is; the host draws one highlight behind all its rows and
/// moves it. A highlight drawn by each row (a matched geometry pair) left two copies during a slide,
/// and the one fading out passed over the new row's name and dimmed it.
public struct SelectionBackground: View {
    let color: Color
    let radius: CGFloat
    let id: AnyHashable
    @Environment(\.selectionSpace) private var space
    @Environment(\.reducesMotion) private var reduced

    public init(_ color: Color, radius: CGFloat, id: AnyHashable = "selection") {
        self.color = color
        self.radius = radius
        self.id = id
    }

    public var body: some View {
        if space != nil, !reduced {
            Color.clear
                .anchorPreference(key: SelectionSpots.self, value: .bounds) {
                    [SelectionSpot(id: id, bounds: $0, color: color, radius: radius)]
                }
                // Gone at once when the row is no longer picked. One that faded out still gave its
                // place, so during a slide one highlight had two places and could go the wrong way.
                .transition(.identity)
        } else {
            RoundedRectangle(cornerRadius: radius).fill(color)
        }
    }
}

/// Where a host's picked row is, and how its highlight looks.
struct SelectionSpot {
    let id: AnyHashable
    let bounds: Anchor<CGRect>
    let color: Color
    let radius: CGFloat
}

struct SelectionSpots: PreferenceKey {
    static var defaultValue: [SelectionSpot] { [] }

    static func reduce(value: inout [SelectionSpot], nextValue: () -> [SelectionSpot]) {
        value += nextValue()
    }
}

extension View {
    /// Draws the highlight of the `SelectionBackground`s inside, behind everything in this view,
    /// where the picked row is. It slides when the pick changes in an animated update.
    public func selectionHost(_ space: Namespace.ID) -> some View {
        environment(\.selectionSpace, space)
            .backgroundPreferenceValue(SelectionSpots.self) { spots in
                GeometryReader { proxy in
                    ForEach(spots, id: \.id) { spot in
                        let frame = proxy[spot.bounds]
                        RoundedRectangle(cornerRadius: spot.radius)
                            .fill(spot.color)
                            .frame(width: frame.width, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY)
                    }
                }
            }
            // A host inside another one keeps its highlight to itself.
            .transformPreference(SelectionSpots.self) { $0 = [] }
    }
}

extension EnvironmentValues {
    /// Set by `selectionHost`: the list whose highlight a `SelectionBackground` belongs to.
    @Entry public var selectionSpace: Namespace.ID?
}
