import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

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
        case .transcripts: tr("Transcripts", "회의록")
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
    var page: Page = .transcripts
    /// What the transcript list is narrowed to.
    var filter = TranscriptFilter()
    /// The filter panel is open, and the tab it shows.
    var choosingFilter = false
    /// The panel that adds a favorite is open, over any page.
    var addingFavorite = false
    var filterTab = FilterTab.days
    /// The picked transcript.
    var transcript: UUID?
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
    var meetingList = ListMemory()
    var peopleList = ListMemory()
    var groupList = ListMemory()
    /// People shows its Groups tab.
    var showsGroups = false
    /// Teach voices is open over People; how far it got is kept by the voice teacher.
    var teaching = false
    /// The picked folder, the picked plugin, and the Settings section showing.
    var folder: UUID?
    var plugin: UUID?
    var settingsSection = SettingsSection.general

    /// What a key or a menu item asks of the page showing. Each page and detail acts on its own ones.
    enum Command: Equatable {
        case new, upload, find, rename, delete, previous, next, playPause, back, forward
    }

    /// One press: a new id each time, so the same command twice in a row still arrives.
    struct Request: Equatable {
        let command: Command
        let id = UUID()
    }

    /// Cleared once a page has acted on it, so a page shown later doesn't act on it again.
    var request: Request?

    /// Whether the page showing has something for a key to act on; otherwise the key keeps its usual job.
    func takes(_ command: Command) -> Bool {
        switch command {
        case .playPause, .back, .forward: page == .transcripts
        case .previous, .next:
            page == .transcripts || page == .meetings || page == .people && !teaching || page == .folders
                || page == .plugins || page == .settings
        case .rename:
            page == .transcripts || page == .meetings || page == .people && !teaching || page == .plugins
        case .delete:
            page == .transcripts || page == .meetings || page == .people && !teaching || page == .folders || page == .plugins
        case .new, .upload, .find: true
        }
    }

    /// What ⌘N makes on the page showing, for the File menu. Settings makes nothing.
    var newTitle: String {
        switch page {
        case .upload, .transcripts: tr("New Transcript…", "새 회의록…")
        case .meetings: tr("New Meeting", "새 회의")
        case .people where showsGroups: tr("New Group", "새 그룹")
        case .people: tr("New Person", "새 사람")
        case .folders: tr("Add Folder…", "폴더 추가…")
        case .plugins: tr("Add Plugin…", "플러그인 추가…")
        case .settings: tr("New", "새로 만들기")
        }
    }

    func send(_ command: Command) {
        if command == .upload {
            page = .upload
        }
        request = Request(command: command)
    }

    func open(transcript id: UUID) {
        filter = TranscriptFilter()
        transcriptSearch = ""
        transcript = id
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(ModelStore.self) private var models
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(Uploader.self) private var uploader
    /// The setup guide stays a moment after the last step, so it can say Tact is ready. With the intro's
    /// cards open it stays until a click.
    @State private var finishing = false

    /// The cards were left halfway, as when Tact reopened for system audio.
    private var introOpen: Bool { settings.introStarted && !settings.introSeen }

    var body: some View {
        let ready = models.isReady(modelID: settings.modelID)
        let locked = !ready || finishing || introOpen
        // One frame for both, so unlocking only lights the sidebar and swaps the panel: the guide goes at
        // once and the first page fades in, never the two on top of each other.
        frame(sidebar: Sidebar(settingUp: locked)
            .opacity(locked ? 0.35 : 1)
            .allowsHitTesting(!locked)
            .accessibilityHidden(locked)) {
            ZStack {
                if locked {
                    SetupPage(finish: open).transition(.asymmetric(insertion: .identity, removal: .identity))
                } else {
                    page
                        .id(navigation.page)
                        .transition(Motion.page(reduced: reduced))
                }
            }
            .animation(Motion.page, value: navigation.page)
            .overlay {
                ZStack {
                    if navigation.addingFavorite, !locked {
                        FavoritePanel { navigation.addingFavorite = false }.transition(.opacity)
                    }
                }
                .animation(Motion.menuIn, value: navigation.addingFavorite)
            }
            .onChange(of: navigation.page) { navigation.addingFavorite = false }
        }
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
            if ready, !introOpen {
                settings.introSeen = true
                finishing = false
            }
        }
        .onChange(of: uploader.recordingID.flatMap(library.recording)?.status, initial: true) {
            // The finished transcript opens by itself, unless the user has gone to another page.
            if let done = uploader.follow(), navigation.page == .upload {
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

    @ViewBuilder
    private var page: some View {
        switch navigation.page {
        case .transcripts: TranscriptsPage()
        case .meetings: MeetingsPage()
        case .people: PeoplePage()
        case .upload: UploadPage()
        case .folders: FoldersPage()
        case .plugins: PluginsPage()
        case .settings: SettingsPage()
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
        .menuHost()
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
    /// What the highlight is on. It follows `picked` and always slides there, near or far, like the
    /// highlight in a page's list: jumping on far picks made the sidebar seem to skip its motion.
    @State private var lit: AnyHashable?

    /// Nothing recorded yet: no favorites, counts or progress to show.
    private var quiet: Bool { settingUp || library.recordings.isEmpty }

    /// Plugins is listed only while Settings has plugins on.
    private var pages: [Page] { Page.sidebar(plugins: settings.pluginsEnabled) }

    var body: some View {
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
                row(page)
                    .padding(.bottom, page == .upload ? 12 : 0)
                    .transition(Motion.reveal)
            }

            favoritesHeader
            if !quiet, library.favorites.isEmpty {
                Text(tr("Click + to keep a meeting or person here and open its transcripts at once.",
                        "+를 눌러 회의나 사람을 추가하면 회의록을 여기서 바로 볼 수 있어요."))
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
                            selected: (lit ?? picked) == AnyHashable(favorite.id)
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
            row(.settings)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .selectionHost(selection)
        // Set from the start: while it is empty the highlight follows `picked` straight away, so the
        // first pick after the window opened jumped instead of sliding.
        .onAppear { lit = picked }
        .onChange(of: picked) { _, new in
            withAnimation(Motion.selection) { lit = new }
        }
        .animation(Motion.row, value: pages)
    }

    /// What the sidebar shows as picked: a page, or a favorite.
    private var picked: AnyHashable {
        selectedFavorite.map { AnyHashable($0) } ?? AnyHashable(navigation.page)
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

    private func row(_ page: Page) -> some View {
        SidebarRow(
            icon: page.icon,
            title: page.title,
            count: count(page),
            selected: !settingUp && (lit ?? picked) == AnyHashable(page),
            update: page == .settings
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
                RowName(favorite.name, picked: selected)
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
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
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
        navigation.filter = favorite.filter
        navigation.choosingFilter = false
        navigation.addingFavorite = false
        navigation.page = .transcripts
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
        try? library.update(renamed)
    }
}

struct SidebarRow: View {
    let icon: String
    let title: String
    let count: Int?
    let selected: Bool
    /// Leads to an update that is out.
    var update = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                RowName(title, picked: selected).updateDot(update)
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
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .zIndex(selected ? -1 : 0)
    }
}

/// Bottom of the sidebar while something is transcribing.
struct ProcessingCard: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Library.self) private var library

    var body: some View {
        if let current = queue.current, let recording = library.recording(current.recordingID) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(tr("Processing", "처리 중"))
                    Spacer()
                    Text("\(Int(current.progress.fraction * 100))%").monospacedDigit()
                        .numberRoll(Int(current.progress.fraction * 100))
                }
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                Text(recording.title).textRole(.secondary).lineLimit(1)
                ProgressView(value: current.progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(Palette.on)
                Text(stageText(current.progress.stage))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(10)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.hairline))
        }
    }

    private func stageText(_ stage: EngineProgress.Stage) -> String {
        let waiting = max(0, queue.waitingCount)
        return waiting > 0 ? "\(stage.title) · " + tr("\(waiting) waiting", "\(waiting)개 대기") : stage.title
    }
}

extension EngineProgress.Stage {
    @MainActor var title: String {
        switch self {
        case .loading: tr("Starting", "시작 중")
        case .transcribing: tr("Transcribing", "변환 중")
        case .findingSpeakers: tr("Finding speakers", "참석자 구분 중")
        case .downloading: tr("Downloading models", "모델 다운로드 중")
        }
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
