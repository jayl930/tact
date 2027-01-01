import DesignSystem
import SwiftUI
import TactCore

/// Sidebar order: Upload is the one action, so it sits on top, apart from the rest; Settings is pinned
/// to the bottom. Plugins shows under Folders unless Settings turns plugins off.
enum Page: CaseIterable, Identifiable {
    case upload, transcripts, meetings, people, folders, plugins, settings

    var id: Self { self }

    static let main: [Page] = [.upload, .transcripts, .meetings, .people, .folders]

    /// The pages in the sidebar's top part, in its order: Plugins joins them while Settings has it on.
    static func sidebar(plugins: Bool) -> [Page] { main + (plugins ? [.plugins] : []) }

    @MainActor var title: String {
        switch self {
        case .upload: tr("Upload", "업로드")
        case .transcripts: tr("Notes", "기록")
        case .meetings: tr("Meetings", "회의")
        case .people: tr("People", "사람")
        case .folders: tr("Folders", "폴더")
        case .plugins: tr("Plugins", "플러그인")
        case .settings: tr("Settings", "설정")
        }
    }

    var icon: String {
        switch self {
        case .upload: "waveform.badge.plus"
        case .transcripts: "doc.text"
        case .meetings: "calendar"
        case .people: "person.2"
        case .folders: "folder"
        case .plugins: "powerplug"
        case .settings: "slider.horizontal.3"
        }
    }
}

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
    /// The setup has the page's place. Only keys ask this too.
    @ObservationIgnored var settingUp = false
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
    var makesNew: Bool { page != .settings && !(page == .people && teaching) }

    /// The page showing has a search field for ⌘F. People has none while voices are taught.
    var searches: Bool { page == .transcripts || page == .meetings || page == .people && !teaching }

    func send(_ command: Command) {
        if command == .upload {
            page = .upload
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

/// Sidebar plus an inset content panel; the setup guide until the models are installed.
struct MainWindow: View {
    @Environment(Navigation.self) private var navigation
    @Environment(ModelStore.self) private var models
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(Uploader.self) private var uploader
    /// The setup guide stays a moment after the last step, so it can say Tact is ready. With the intro's
    /// cards open it stays until a click.
    @State private var finishing = false

    var body: some View {
        let ready = models.isReady(modelID: settings.modelID)
        let locked = !ready || finishing || settings.introOpen
        // One frame for both, so unlocking only lights the sidebar and swaps the panel: the guide goes at
        // once and the first page fades in, never the two on top of each other.
        frame(sidebar: Sidebar(settingUp: locked)
            .opacity(locked ? 0.35 : 1)
            .allowsHitTesting(!locked)
            .accessibilityHidden(locked)) {
            ZStack {
                if locked {
                    // It takes what keys and menus send, and does nothing with it. Left waiting, ⌘O would
                    // open its panel once the setup is done.
                    SetupPage(finish: open)
                        .onRequest(Set(Navigation.Command.allCases), initial: true) { _ in }
                        .transition(.identity)
                } else {
                    PageContent(page: navigation.page)
                        .id(navigation.page)
                        .transition(Motion.arrival)
                        .accessibilityHidden(navigation.showsIntro)
                }
            }
            .animation(Motion.page, value: navigation.page)
            .overlay {
                ZStack {
                    if navigation.showsIntro, !locked {
                        IntroAgain { navigation.showsIntro = false }.transition(Motion.arrival)
                    }
                    if navigation.addingFavorite, !locked {
                        FavoritePanel { navigation.addingFavorite = false }.transition(Motion.dissolve)
                    }
                }
                .animation(Motion.menuIn, value: navigation.addingFavorite)
                .animation(Motion.page, value: navigation.showsIntro)
            }
            .onChange(of: navigation.page) { navigation.addingFavorite = false }
        }
        .onChange(of: locked, initial: true) { _, now in navigation.settingUp = now }
        .onChange(of: ready) { wasReady, isReady in
            guard isReady, !wasReady else {
                return
            }
            finishing = true
            guard settings.introSeen else {
                return
            }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                open()
            }
        }
        // Set up before there was an intro: the window just opens.
        .onAppear {
            if ready, !settings.introOpen {
                settings.introSeen = true
                finishing = false
            }
        }
        .onChange(of: uploader.recordingID.flatMap(library.recording)?.status, initial: true) {
            // The finished transcript opens by itself, unless the user has gone to another page.
            if let done = uploader.follow(), navigation.page == .upload, !navigation.showsIntro {
                navigation.open(transcript: done)
            }
        }
    }

    private func open() {
        withAnimation(Motion.unlock) {
            settings.introSeen = true
            finishing = false
        }
    }

    private func frame(sidebar: some View, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 208)
            Group(content: content)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
                .padding([.top, .trailing, .bottom], 8)
        }
        .menuHost { navigation.menuOpen = $0 }
        .foregroundStyle(Palette.text)
        .background(Palette.sidebar)
        .ignoresSafeArea()
    }
}

struct Sidebar: View {
    @Environment(Library.self) private var library
    @Environment(Uploader.self) private var uploader
    @Environment(Navigation.self) private var navigation
    @Environment(AppSettings.self) private var settings
    /// Next to the setup guide nothing is picked yet.
    var settingUp = false
    @Namespace private var selection
    /// The pointer is on the ?, not on the Settings row under it.
    @State private var onIntro = false

    /// What the sidebar shows as picked: a page, a favorite, or the ? while the intro is open.
    private enum Pick: Hashable {
        case page(Page), favorite(UUID), intro
    }

    /// Nothing recorded yet: no favorites, counts or progress to show.
    private var quiet: Bool { settingUp || library.recordings.isEmpty }

    /// Plugins is listed only while Settings has plugins on.
    private var pages: [Page] { Page.sidebar(plugins: settings.pluginsEnabled) }

    var body: some View {
        // The highlight always slides to the pick, near or far: jumping on far picks read as skipping.
        Highlight(picked) { lit in
            rows(lit: lit)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .selectionHost(selection)
        .animation(Motion.row, value: pages)
    }

    private func rows(lit: Pick?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image("AppMark")
                    .resizable()
                    .frame(width: 22, height: 22)
                // The name is beside it; the mark itself says nothing more.
                .accessibilityHidden(true)
                Text("Tact").textRole(.section)
            }
            .padding(.horizontal, 6)
            .padding(.top, 44)
            .padding(.bottom, 14)

            ForEach(pages) { page in
                row(page, lit: lit)
                    .padding(.bottom, page == .upload ? 12 : 0)
                    .transition(Motion.reveal)
            }

            favoritesHeader
            if !quiet, library.favorites.isEmpty {
                Text(tr("Click + to pin a meeting or person here for quick access.",
                        "+를 눌러 자주 찾는 회의나 사람을 고정해 두세요."))
                    .textRole(.small)
                    .lineSpacing(2)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 2)
                    .transition(.identity)
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(quiet ? [] : library.favorites) { favorite in
                        FavoriteRow(
                            favorite: favorite,
                            count: library.recordings.count(where: favorite.filter.matches),
                            selected: lit == .favorite(favorite.id)
                        )
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)

            Spacer(minLength: 0)
            // The Upload page shows its own progress.
            if !quiet, !(navigation.page == .upload && uploader.isRunning) {
                ProcessingCard()
                    .padding(.bottom, 8)
            }
            // As wide as the other rows, with the ? where they have their count. The setup shows the
            // same cards by itself.
            row(.settings, lit: lit).overlay(alignment: .trailing) {
                IntroButton(selected: !settingUp && lit == .intro, hovering: $onIntro).opacity(settingUp ? 0 : 1)
            }
        }
    }

    private var picked: Pick {
        navigation.showsIntro ? .intro : selectedFavorite.map(Pick.favorite) ?? .page(navigation.page)
    }

    private var selectedFavorite: UUID? {
        guard navigation.page == .transcripts, !navigation.filter.isEmpty else {
            return nil
        }
        return library.favorites.first { $0.filter == navigation.filter }?.id
    }

    /// The + opens the panel that adds one, over the page showing.
    private var favoritesHeader: some View {
        HStack {
            Text(tr("Favorites", "즐겨찾기"))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
            Spacer()
            ActionButton(tr("New favorite", "즐겨찾기 추가"), systemImage: "plus", kind: .quiet, iconOnly: true, size: Metrics.smallControl) {
                navigation.choosingFilter = false
                // One thing over the page at a time, as when the ? closes the panel.
                navigation.showsIntro = false
                navigation.addingFavorite = true
            }
            .disabled(quiet)
            .opacity(quiet ? 0 : 1)
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.top, 12)
        .padding(.bottom, 2)
    }

    private func row(_ page: Page, lit: Pick?) -> some View {
        SidebarRow(
            icon: page.icon,
            title: page.title,
            count: count(page),
            selected: !settingUp && lit == .page(page),
            update: page == .settings,
            covered: page == .settings && onIntro
        ) {
            navigation.page = page
            navigation.filter = TranscriptFilter()
            navigation.choosingFilter = false
            navigation.addingFavorite = false
        }
    }

    private func count(_ page: Page) -> Int? {
        guard !quiet else {
            return nil
        }
        return switch page {
        case .transcripts: library.recordings.count
        case .meetings: library.meetings.count
        case .people: library.people.count
        case .folders: library.folders.count
        case .plugins: library.plugins.count
        case .upload, .settings: nil
        }
    }
}

/// A saved filter. Click shows its transcripts; double-click (or the right-click menu) renames it.
private struct FavoriteRow: View {
    @Environment(Library.self) private var library
    @Environment(Deletions.self) private var deletions
    @Environment(Navigation.self) private var navigation
    let favorite: Favorite
    let count: Int
    let selected: Bool
    @State private var renaming = false
    @State private var name = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Palette.favorite(favorite.colorIndex)).frame(width: 8, height: 8).frame(width: 16)
            if renaming {
                TextField("", text: $name)
                    .textFieldStyle(.plain)
                    .typing($focused)
                    .onSubmit { focused = false }
                    .onExitCommand {
                        name = favorite.name
                        focused = false
                    }
                    .onChange(of: focused) { _, now in
                        if !now {
                            rename()
                        }
                    }
                    .onLeave(rename)
                    .accessibilityLabel(tr("Name", "이름"))
            } else {
                RowName(favorite.name)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(count)")
                .textRole(.small)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
        }
        .textRole(.body)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background { RowBackground(selected: selected, hovering: hovering, color: Palette.sidebarSelected, radius: 7) }
        .contentShape(Rectangle())
        .tracksHover($hovering)
        .onTapGesture(perform: open)
        .simultaneousGesture(TapGesture(count: 2).onEnded { startRenaming() })
        .contextMenu {
            Button(tr("Rename", "이름 변경")) { startRenaming() }
            Button(tr("Remove", "제거")) { deletions.delete(favorite) }
        }
        .accessibilityElement(children: renaming ? .contain : .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
        .zIndex(selected ? -1 : 0)
    }

    private func open() {
        guard !renaming else {
            return
        }
        navigation.open(notes: favorite.filter)
        navigation.choosingFilter = false
        navigation.addingFavorite = false
    }

    private func startRenaming() {
        guard !renaming else {
            return
        }
        name = favorite.name
        renaming = true
    }

    private func rename() {
        guard renaming else {
            return
        }
        renaming = false
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != favorite.name else {
            return
        }
        var renamed = favorite
        renamed.name = name
        SaveTrouble.telling { try library.update(renamed) }
    }
}

struct SidebarRow: View {
    let icon: String
    let title: String
    let count: Int?
    let selected: Bool
    /// Leads to an update that is out.
    var update = false
    /// The pointer is on a button of its own at the row's end.
    var covered = false
    let action: () -> Void
    @State private var inside = false

    private var hovering: Bool { inside && !covered }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                RowName(title).updateDot(update)
                Spacer()
                if let count, count > 0 {
                    Text("\(count)")
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
            }
            .textRole(.body)
            .foregroundStyle(selected ? Palette.text : Palette.secondary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background { RowBackground(selected: selected, hovering: hovering, color: Palette.sidebarSelected, radius: 7) }
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 7))
        .tracksHover($inside)
        .animation(Motion.hovering(hovering), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .zIndex(selected ? -1 : 0)
    }
}

extension View {
    /// Runs `action` when a key or menu item sends one of `commands` while this view is showing.
    /// `initial` also takes one sent just before it appeared, such as Upload opening its page.
    func onRequest(_ commands: Set<Navigation.Command>, initial: Bool = false,
                   perform action: @escaping (Navigation.Command) -> Void) -> some View {
        modifier(RequestHandler(commands: commands, initial: initial, action: action))
    }
}

private struct RequestHandler: ViewModifier {
    @Environment(Navigation.self) private var navigation
    let commands: Set<Navigation.Command>
    let initial: Bool
    let action: (Navigation.Command) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: navigation.request, initial: initial) { _, request in
            if let request, commands.contains(request.command) {
                navigation.request = nil
                action(request.command)
            }
        }
    }
}
