import Observation
import SwiftUI
import TactCore

/// What the main window shows. The sidebar and the popover send people to a page or a filter.
@MainActor
@Observable
final class Navigation {
    /// Going to a page, also the one showing, closes the intro over it.
    var page: Page = .transcripts { didSet { closeIntro() } }
    /// The first run's cards are open again, over the page.
    var showsIntro = false
    /// What the transcript list is narrowed to.
    var filter = TranscriptFilter()
    /// The filter panel is open, and the tab it shows.
    var choosingFilter = false
    /// The panel that adds a favorite is open, over any page.
    var addingFavorite = false
    /// A menu hangs over the page (`menuHost`). Only keys ask, so nothing is drawn again for it.
    @ObservationIgnored var menuOpen = false
    /// The setup has the page's place, and keys and menus have nothing to act on.
    var settingUp = false
    var filterTab = FilterTab.days
    /// The picked transcript.
    var transcript: UUID?
    /// The notes the list shows, in its order, for what comes after one of them is deleted.
    @ObservationIgnored var listedTranscripts: [UUID] = []
    /// Transcripts show their Summary side, where they have one. Kept from one transcript to the
    /// next, and while another page is open.
    var showsSummary = false
    /// A meeting to show on the Meetings page, sent from the popover.
    var meeting: UUID?

    // What each page showed when it was left, so going back to it finds it the same.
    var transcriptSearch = ""
    /// The last search through the transcripts' text and what it found, so coming back to the list
    /// shows its results at once instead of an empty list while it looks again.
    var transcriptQuery = ""
    var transcriptsSaying: [UUID: TextMatch] = [:]
    /// How tall the rows of those are, which show the line that says it.
    var sayingHeights: [UUID: CGFloat] = [:]
    var meetingList = ListMemory()
    var peopleList = ListMemory()
    var groupList = ListMemory()
    /// People shows its Groups tab.
    var showsGroups = false
    /// Teach voices is open over People; how far it got is kept by its session.
    var teaching = false
    /// The picked folder, the picked plugin, and the Settings section showing.
    var folder: UUID?
    var plugin: UUID?
    var settingsSection = SettingsSection.general

    /// What a key or a menu item asks of the page showing. Each page and detail acts on its own ones.
    /// `showNote` is a click on the row of the note that is open: the note, not its page for learning voices.
    enum Command: CaseIterable {
        case new, upload, find, rename, delete, previous, next, playPause, back, forward, showNote
    }

    /// One press: a new id each time, so the same command twice in a row still arrives.
    struct Request: Equatable {
        let command: Command
        let id = UUID()
    }

    /// Cleared once a page has acted on it, so a page shown later doesn't act on it again.
    var request: Request?

    /// A menu or the filter's panel hangs over the page.
    var isUnderMenu: Bool { menuOpen || choosingFilter }

    /// Whether the page showing has something for a key to act on; otherwise the key keeps its usual job.
    func takes(_ command: Command) -> Bool {
        // The page isn't there yet, or is behind the intro, a panel or a menu.
        guard !settingUp, !showsIntro, !addingFavorite, !isUnderMenu else {
            return false
        }
        return switch command {
        case .playPause, .back, .forward: page == .transcripts
        case .previous, .next:
            page == .transcripts || page == .meetings || page == .people && !teaching || page == .folders
                || page == .plugins || page == .settings
        case .rename:
            page == .transcripts || page == .meetings || page == .people && !teaching || page == .plugins
        case .delete:
            page == .transcripts || page == .meetings || page == .people && !teaching || page == .folders || page == .plugins
        case .new, .upload, .find, .showNote: true
        }
    }

    /// What ⌘N makes on the page showing, for the File menu. Settings makes nothing.
    var newTitle: String {
        switch page {
        case .upload, .transcripts: tr("New Note…", "새 기록…")
        case .meetings: tr("New Meeting", "새 회의")
        case .people where showsGroups: tr("New Group", "새 그룹")
        case .people: tr("New Person", "새 사람")
        case .folders: tr("Add Folder…", "폴더 추가…")
        case .plugins: tr("Add Plugin…", "플러그인 추가…")
        case .settings: tr("New", "새로 만들기")
        }
    }

    /// The page showing makes something for ⌘N. People doesn't while voices are taught.
    var makesNew: Bool { !settingUp && page != .settings && !(page == .people && teaching) }

    /// The page showing has a search field for ⌘F. People has none while voices are taught.
    var searches: Bool { !settingUp && (page == .transcripts || page == .meetings || page == .people && !teaching) }

    /// The page showing has something for the Playback menu to play.
    var plays: Bool { !settingUp && page == .transcripts }

    func send(_ command: Command) {
        guard !settingUp else {
            return
        }
        if command == .upload {
            page = .upload
        }
        // The search field is under the filter's panel.
        if command == .find {
            choosingFilter = false
        }
        closeIntro()
        request = Request(command: command)
    }

    private func closeIntro() {
        if showsIntro {
            showsIntro = false
        }
    }

    func open(transcript id: UUID) {
        filter = TranscriptFilter()
        transcriptSearch = ""
        transcript = id
        page = .transcripts
    }

    /// Notes with all that `filter` lets through: a search left there would hide some.
    func open(notes filter: TranscriptFilter) {
        self.filter = filter
        transcriptSearch = ""
        page = .transcripts
    }
}

/// A list page's pick and search.
struct ListMemory {
    var selection: UUID?
    var search = ""
}
