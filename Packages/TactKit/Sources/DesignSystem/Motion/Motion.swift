import SwiftUI

/// Every movement in the window, by what it is for. Short, 0.12 to 0.3 s, and the same
/// kind of change always moves the same way. With Reduce Motion on, things only fade: nothing slides,
/// grows or moves.
public enum Motion {
    /// The pointer enters anything: quick.
    public static let hover = Animation.easeOut(duration: 0.12)
    /// The pointer leaves: a little softer, so a pointer sweeping a list leaves a calm trail.
    public static let unhover = Animation.easeOut(duration: 0.2)
    /// `hover` coming in, `unhover` going out.
    public static func hovering(_ on: Bool) -> Animation { on ? hover : unhover }
    /// Another page from the sidebar: the new one fades in and rises 4 pt.
    public static let page = Animation.easeOut(duration: 0.18)
    /// The window opening up after the setup guide: the sidebar lights and the first page fades in.
    public static let unlock = Animation.easeInOut(duration: 0.4)
    /// A picked row's background moving to the next one picked, in the sidebar and the lists. The
    /// detail beside a list changes at once: a fade there made a big detail draw again on every frame.
    public static let selection = Animation.spring(duration: 0.25, bounce: 0)
    /// A segmented control's thumb moving to the choice. Quicker than a list's highlight: the list's
    /// spring took 21 frames here, most of it a slow settle on a short way.
    public static let segment = Animation.snappy(duration: 0.22)
    /// A view that slides in over the page, like Teach voices, and the page coming back.
    public static let push = Animation.spring(duration: 0.3, bounce: 0)
    /// One part of a line swapping for another, like a name's buttons for its field, a status word for
    /// the next, or a fill or color that changes with a state.
    public static let swap = Animation.easeOut(duration: 0.15)
    /// Something opening or closing in place: a delete question, a row added or removed, a list
    /// narrowed by search or a filter. A curve, not a spring: a spring of the same length settled
    /// longer and dropped more frames while typing in search.
    public static let row = Animation.easeOut(duration: 0.2)
    /// Something that turns to the next of a few, round and round: a popover tile's value and dots,
    /// the meeting shown in the popover, when transcription starts.
    public static let cycle = Animation.smooth(duration: cycleSeconds)
    /// How long `cycle` takes, for code that waits it out before taking the next step.
    public static let cycleSeconds: TimeInterval = 0.35
    /// Scrolling to a place Tact picked: the line being played, a search match.
    public static let scroll = Animation.easeInOut(duration: 0.25)
    /// A whole state of a page or box swapped for another (Upload before and after a file), and a
    /// part dimmed while another is looked at.
    public static let fade = Animation.easeInOut(duration: 0.25)
    /// Pausing and resuming a recording: the bars settle, the timer dims.
    public static let pause = Animation.easeInOut(duration: 0.3)
    /// A press: the fill deepens and the control dips at once, then eases back.
    public static func press(_ down: Bool) -> Animation { .easeOut(duration: down ? 0.06 : 0.16) }
    /// A progress bar moving on. Never back: a new task starts it at 0 at once.
    public static let progress = Animation.smooth(duration: 0.3)
    /// A file held over the Upload page lifting the card.
    public static let lift = Animation.spring(response: 0.3, dampingFraction: 0.75)
    /// A menu opening, and closing a little slower, like the system's.
    public static let menuIn = Animation.easeOut(duration: 0.12)
    public static let menuOut = Animation.easeOut(duration: menuOutSeconds)
    /// How long `menuOut` takes, for a fade done outside SwiftUI, like the popover's panel.
    public static let menuOutSeconds: TimeInterval = 0.15
    /// A filter chip coming in or going.
    public static let chip = Animation.easeOut(duration: 0.2)
    /// Anything opening or closing in the popover, and the popover's own height with it.
    public static let fold = Animation.timingCurve(0.3, 0, 0.2, 1, duration: foldSeconds)
    /// How long `fold` takes, for code that waits until the popover has its new height.
    public static let foldSeconds: TimeInterval = 0.35
    /// People picked in the popover's grid moving to the front. The one movement that bounces.
    public static let reorder = Animation.spring(duration: 0.42, bounce: 0.18)
    /// How long work may take before a spinner shows.
    public static let spinnerDelay = Duration.milliseconds(300)
    /// The line that moves while Tact waits for an answer it can't measure. The one motion that repeats.
    public static let waiting = Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true)
    /// How long "Saved" stays after a change is saved.
    public static let savedFor = Duration.milliseconds(1200)

    /// A new page: fades in in place; the old one goes at once, so the two never show together. It
    /// does not rise: every page's header sits in the same band, and a header that moves reads as a jump.
    public static func page(reduced _: Bool) -> AnyTransition {
        .asymmetric(insertion: .opacity, removal: .identity)
    }

    /// Something opening in place: it fades while the space for it opens.
    public static var reveal: AnyTransition { .opacity }

    /// A menu: fades in from 98 %, fades out.
    public static func menu(anchor: UnitPoint, reduced: Bool) -> AnyTransition {
        let appear: AnyTransition = reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: anchor))
        return .asymmetric(insertion: appear.animation(menuIn), removal: AnyTransition.opacity.animation(menuOut))
    }

    /// A filter chip: fades in from 90 %, and goes at once, like a list's rows: the list it narrowed
    /// changes in that frame, and a chip still fading sat over the rows moving up under it.
    public static func chip(reduced: Bool) -> AnyTransition {
        let appear = reduced ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.9))
        return .asymmetric(insertion: appear.animation(chip), removal: .identity)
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
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        content
            // The system's Replace takes about 0.45 s on its own; twice as fast is the 0.25 s of an icon swap.
            .contentTransition(reduced ? .opacity : .symbolEffect(.replace, options: .speed(1.8)))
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
    @Environment(\.accessibilityReduceMotion) private var reduced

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
