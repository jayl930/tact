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
}
