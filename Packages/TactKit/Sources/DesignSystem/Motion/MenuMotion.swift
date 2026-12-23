import AppKit
import SwiftUI

/// How menus come and go: `Motion.menu`, which only fades with Reduce Motion on.
@MainActor
public enum MenuMotion {
    public static func transition(anchor: UnitPoint) -> AnyTransition {
        Motion.menu(anchor: anchor, reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}
