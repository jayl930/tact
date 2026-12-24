import SwiftUI
import Testing
@testable import DesignSystem

/// The colour of a text under the pointer. Only the way between its two colours is mixed: at rest and
/// under the pointer the text has the colour it was given, so nothing about it changed but the easing.
struct HoverTintTests {
    @Test func theEndsAreTheColoursThemselves() {
        let rest = Palette.secondary
        let over = Palette.text
        #expect(rest.partway(to: over, by: 0) == rest)
        #expect(rest.partway(to: over, by: 1) == over)
        // A curve that runs a hair past its ends still gives them.
        #expect(rest.partway(to: over, by: -0.01) == rest)
        #expect(rest.partway(to: over, by: 1.01) == over)
    }

    @Test func onTheWayItIsNeither() {
        let mixed = Palette.secondary.partway(to: Palette.text, by: 0.5)
        #expect(mixed != Palette.secondary)
        #expect(mixed != Palette.text)
    }

    /// A picked title has the pointer's colour already: it is not mixed with itself on the way.
    @Test func aColourOnItsWayToItselfStaysItself() {
        #expect(Palette.text.partway(to: Palette.text, by: 0.5) == Palette.text)
    }
}
