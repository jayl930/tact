import DesignSystem
import SwiftUI

extension PopoverModel.TileKind {
    /// Stands in for the tile's label.
    var icon: String {
        switch self {
        case .mode: "person.2"
        case .language: "globe"
        case .folder: "folder"
        }
    }

    /// What its "?" explains; a language needs none.
    var explanation: Explanation? {
        switch self {
        case .mode: .mode
        case .language: nil
        case .folder: .place
        }
    }
}

/// The "?" right after the timing word, wherever the word ends. The word itself takes the clicks.
struct TimingMark: View {
    @Environment(PopoverModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let title: String

    var body: some View {
        if settings.showsExplanations {
            Text(title)
                .font(.system(size: 12))
                .fixedSize()
                .foregroundStyle(.clear)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay(alignment: .trailing) {
                    ExplanationMark(about: .timing) { model.explaining = .timing }.offset(x: 20)
                }
        }
    }
}
