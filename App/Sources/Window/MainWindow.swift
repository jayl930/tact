import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// Sidebar order: Import is the one action, so it sits on top, apart from the rest; Settings is pinned
/// to the bottom.
enum Page: String, CaseIterable, Identifiable {
    case importAudio = "Import"
    case transcripts = "Transcripts"
    case meetings = "Meetings"
    case people = "People"
    case folders = "Folders"
    case settings = "Settings"

    var id: String { rawValue }

    static let main: [Page] = [.importAudio, .transcripts, .meetings, .people, .folders]

    var icon: String {
        switch self {
        case .importAudio: "waveform.badge.plus"
        case .transcripts: "doc.text"
        case .meetings: "calendar"
        case .people: "person.2"
        case .folders: "folder"
        case .settings: "slider.horizontal.3"
        }
    }
}

/// Which page the main window shows; the popover can send people straight to Settings.
@MainActor
@Observable
final class Navigation {
    var page: Page = .transcripts
    var meetingFilter: UUID?
}

/// Sidebar plus an inset content panel; the setup guide until the models are installed.
struct MainWindow: View {
    @Environment(Navigation.self) private var navigation
    @Environment(ModelStore.self) private var models
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if models.isReady(modelID: settings.modelID) {
            pages
        } else {
            SetupPage()
                .foregroundStyle(Palette.text)
                .background(Palette.background)
        }
    }

    private var pages: some View {
        @Bindable var navigation = navigation
        let page = navigation.page
        return HStack(spacing: 0) {
            Sidebar(page: $navigation.page, meetingFilter: $navigation.meetingFilter)
                .frame(width: 208)
            Group {
                switch page {
                case .transcripts: TranscriptsPage(meetingFilter: $navigation.meetingFilter)
                case .meetings: MeetingsPage()
                case .people: PeoplePage()
                case .importAudio: ImportPage()
                case .folders: FoldersPage()
                case .settings: SettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
            .padding([.top, .trailing, .bottom], 8)
        }
        .foregroundStyle(Palette.text)
        .background(Palette.sidebar)
        .ignoresSafeArea()
    }
}

struct Sidebar: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Binding var page: Page
    @Binding var meetingFilter: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image("AppMark")
                    .resizable()
                    .frame(width: 22, height: 22)
                Text("Tact").font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .padding(.top, 44)
            .padding(.bottom, 14)

            ForEach(Page.main) { item in
                row(item)
                    .padding(.bottom, item == .importAudio ? 12 : 0)
            }

            if !library.meetings.isEmpty {
                Text("Recurring")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 8)
                    .padding(.top, 16)
                    .padding(.bottom, 6)
                ForEach(library.meetings) { meeting in
                    let selected = meetingFilter == meeting.id
                    Button {
                        meetingFilter = selected ? nil : meeting.id
                        page = .transcripts
                    } label: {
                        HStack(spacing: 9) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Palette.person(meeting.colorIndex))
                                .frame(width: 10, height: 10)
                                .padding(.horizontal, 2)
                            Text(meeting.name).lineLimit(1)
                            Spacer()
                            Text("\(library.recordings.filter { $0.meetingID == meeting.id }.count)")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(Palette.secondary)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(selected ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()
            ProcessingCard()
                .padding(.bottom, 8)
            row(.settings)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func row(_ item: Page) -> some View {
        SidebarRow(icon: item.icon, title: item.rawValue, count: count(item), selected: page == item) {
            page = item
            if item != .transcripts {
                meetingFilter = nil
            }
        }
    }

    private func count(_ page: Page) -> Int? {
        switch page {
        case .transcripts: library.recordings.count
        case .meetings: library.meetings.count
        case .people: library.people.count
        case .folders: library.folders.count
        case .importAudio, .settings: nil
        }
    }
}

struct SidebarRow: View {
    let icon: String
    let title: String
    let count: Int?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(selected ? Palette.text : Palette.secondary)
                Text(title)
                    .fontWeight(selected ? .semibold : .regular)
                Spacer()
                if let count {
                    Text("\(count)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(selected ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                    Text("Processing")
                    Spacer()
                    Text("\(Int(current.progress.fraction * 100))%").monospacedDigit()
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
                Text(recording.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                ProgressView(value: current.progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(Palette.on)
                Text(stageText(current.progress.stage))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(10)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.hairline))
        }
    }

    private func stageText(_ stage: EngineProgress.Stage) -> String {
        let waiting = max(0, queue.waitingCount)
        let base = switch stage {
        case .loading: "Starting"
        case .transcribing: "Transcribing"
        case .findingSpeakers: "Finding speakers"
        case .downloading: "Downloading models"
        }
        return waiting > 0 ? "\(base) · \(waiting) waiting" : base
    }
}
