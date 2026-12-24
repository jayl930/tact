import DesignSystem
import SwiftUI

/// The apps Tact doesn't ask to record meetings in. Taking one off the list asks for it again.
struct UnaskedApps: View {
    @Binding var apps: [String]

    var body: some View {
        FlowLayout(spacing: Space.small) {
            ForEach(apps, id: \.self) { app in
                let name = MeetingAsker.name(of: app)
                ActionButton(name, systemImage: "xmark") { apps.removeAll { $0 == app } }
                    .help(tr("Ask for \(name) again", "\(name)에서 다시 묻기"))
                    .accessibilityLabel(tr("Ask for \(name) again", "\(name)에서 다시 묻기"))
            }
        }
    }
}
