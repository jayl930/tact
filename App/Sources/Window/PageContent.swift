import DesignSystem
import SwiftUI

/// The page picked in the sidebar. The window swaps it for the next one in a frame, so once the window
/// has gone to another page nothing in this one animates any more (`stillOnceReplaced`): Upload, which
/// empties itself when its file's transcript opens, used to stay over that transcript while it did.
struct PageContent: View {
    let page: Page
    @Environment(Navigation.self) private var navigation

    var body: some View {
        content
            .stillOnceReplaced { [navigation, page] in navigation.page != page }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .transcripts: TranscriptsPage()
        case .meetings: MeetingsPage()
        case .people: PeoplePage()
        case .upload: UploadPage()
        case .folders: FoldersPage()
        case .plugins: PluginsPage()
        case .settings: SettingsPage()
        }
    }
}
