import SwiftUI

/// How a control looks while the pointer is down on it: it dips a little and its fill deepens at once,
/// then eases back, so even a quick click shows. A control that is off shows no press.
public struct PressStyle: ButtonStyle {
    let scale: CGFloat

    public init(scale: CGFloat = 0.96) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        Pressed(label: configuration.label, pressed: configuration.isPressed, scale: scale)
    }

    private struct Pressed: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let scale: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label.pressed(pressed && enabled, scale: scale)
        }
    }
}

/// What a press does to a control, for every button style that shows one: the fill deepens and the
/// control dips at once, then both ease back (`Motion.press`).
struct PressEffect: ViewModifier {
    let down: Bool
    let scale: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.reducesMotion) private var reduced

    func body(content: Content) -> some View {
        content
            .brightness(down ? (scheme == .dark ? 0.1 : -0.07) : 0)
            // With Reduce Motion only the fill deepens.
            .scaleEffect(down && !reduced ? scale : 1)
            .animation(Motion.press(down), value: down)
    }
}

extension View {
    /// Shows this view pressed while `down`. A button style passes its `isPressed`, and false for a
    /// control that is off.
    public func pressed(_ down: Bool, scale: CGFloat = 0.96) -> some View {
        modifier(PressEffect(down: down, scale: scale))
    }
}

/// A row in a page's list while the pointer is down on it: a shade comes in behind it, and the text
/// stays as it is. Dipping or brightening the whole row made its words flicker on every click.
public struct RowPressStyle: ButtonStyle {
    let radius: CGFloat

    public init(radius: CGFloat) {
        self.radius = radius
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: radius)
                    .fill(Palette.rowHover)
                    .opacity(configuration.isPressed ? 1 : 0)
                    .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
            }
    }
}

extension ButtonStyle where Self == PressStyle {
    /// Buttons and tiles.
    public static var pressable: PressStyle { PressStyle() }
    /// A whole row: a smaller dip.
    public static var pressableRow: PressStyle { PressStyle(scale: 0.985) }
    /// A bare icon: a bigger dip, but no deeper than 95 %: more read as a jolt on a small button.
    public static var pressableIcon: PressStyle { PressStyle(scale: 0.95) }
}
