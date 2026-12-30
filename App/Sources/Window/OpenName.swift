import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// Whose menu is open in the row of people over a transcript. What is drawn for it reads it by itself: neither
/// the page nor the paragraphs are made again when a menu opens or closes.
@MainActor
@Observable
final class OpenName {
    private(set) var group: SpeakerGroup?

    func open(_ group: SpeakerGroup) {
        self.group = group
    }

    func close() {
        if group != nil {
            group = nil
        }
    }
}

/// Lets the lines of the one whose menu is open stand out: a paragraph of anyone else is dimmed meanwhile.
/// Not while one speaker is shown alone: anyone else's menu would dim all there is to read.
struct StandsOut: ViewModifier {
    let names: OpenName
    let speaker: Int
    /// Only one speaker's words are shown.
    let alone: Bool

    func body(content: Content) -> some View {
        let lit = alone || names.group?.contains(speaker) ?? true
        // Only the dimming fades: with the animation on the whole paragraph, the paragraphs also slid to their
        // new places when a speaker was named, while the text around them was put there at once.
        content.animation(Motion.fade) { $0.opacity(lit ? 1 : 0.35) }
    }
}
