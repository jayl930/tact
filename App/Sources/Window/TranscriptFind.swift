import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// What the filter panel shows: one kind of thing to narrow the list by at a time.
@MainActor
enum FilterTab: CaseIterable {
    case days, people, meetings, folders

    var title: String {
        switch self {
        case .days: tr("Date", "기간")
        case .people: Page.people.title
        case .meetings: Page.meetings.title
        case .folders: Page.folders.title
        }
    }
}

/// The filter: one panel of a fixed size under the search, in the list's column, with a tab for each
/// kind of thing. Picks apply at once; the panel stays open until a click elsewhere.
struct FilterPanel: View {
    @Environment(Navigation.self) private var navigation
    let height: CGFloat

    static let height: CGFloat = 320

    var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: Space.small) {
            Segmented(selection: $navigation.filterTab, options: FilterTab.allCases, track: Palette.background,
                      thumb: Palette.control, fills: true) { $0.title }
            switch navigation.filterTab {
            case .days: DaysPicker()
            case .people: PeoplePick()
            case .meetings: MeetingPick()
            case .folders: FolderPick()
            }
        }
        .padding(Space.small)
        .frame(height: min(Self.height, max(200, height)), alignment: .top)
    }
}

// MARK: Days

/// A month of days. Two clicks pick the days between them; the month's name picks all of it. Days
/// with transcripts have a dot.
private struct DaysPicker: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    /// The first day of the month showing.
    @State private var month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    /// The first day picked, until the second one is.
    @State private var started: Date?

    private let calendar = Calendar.current
    private var picked: DayRange? { navigation.filter.days }

    var body: some View {
        let shown = DayRange.month(of: month)
        let recorded = Set(library.recordings.lazy.filter { shown.contains($0.startedAt) }.map { calendar.startOfDay(for: $0.startedAt) })
        VStack(spacing: Space.tight) {
            HStack {
                arrow("chevron.left", tr("Previous month", "이전 달"), by: -1)
                Spacer()
                Button {
                    navigation.filter.days = .month(of: month)
                    started = nil
                } label: {
                    let whole = picked == .month(of: month)
                    Text(AppLanguage.current.month(month))
                        .textRole(.body, emphasized: true)
                        .padding(.horizontal, Space.small)
                        .frame(height: 24)
                        .foregroundStyle(whole ? Palette.buttonForeground : Palette.text)
                        .background(whole ? Palette.buttonBackground : .clear, in: RoundedRectangle(cornerRadius: Radius.small))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("The whole month", "이 달 전체"))
                Spacer()
                arrow("chevron.right", tr("Next month", "다음 달"), by: 1)
            }
            HStack(spacing: 0) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, name in
                    Text(name).textRole(.small).foregroundStyle(Palette.secondary).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: 2) {
                ForEach(weeks, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            cell(day, recorded: recorded)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            footer
        }
        .onAppear {
            if let picked {
                month = calendar.dateInterval(of: .month, for: picked.first)?.start ?? month
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, by months: Int) -> some View {
        ActionButton(label, systemImage: symbol, kind: .quiet, iconOnly: true, size: Metrics.smallControl) {
            month = calendar.date(byAdding: .month, value: months, to: month) ?? month
        }
    }

    /// The month in weeks, nil where a week runs into the month before or after.
    private var weeks: [[Date?]] {
        guard let days = calendar.range(of: .day, in: .month, for: month) else {
            return []
        }
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead)
        cells += days.map { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        cells += Array(repeating: nil, count: (7 - cells.count % 7) % 7)
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    private var weekdays: [String] {
        var symbols = Calendar(identifier: .gregorian)
        symbols.locale = Locale(identifier: AppLanguage.current.pick("en_US", "ko_KR"))
        let names = symbols.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(names[first...] + names[..<first])
    }

    @ViewBuilder
    private func cell(_ day: Date?, recorded: Set<Date>) -> some View {
        if let day {
            let inside = picked?.contains(day) == true
            let end = picked.map { $0.first == day || $0.last == day } == true || started == day
            Button { pick(day) } label: {
                VStack(spacing: 2) {
                    Text("\(calendar.component(.day, from: day))")
                        .textRole(.secondary, emphasized: end)
                        .monospacedDigit()
                    Circle()
                        .fill(recorded.contains(day) ? (end ? Palette.buttonForeground : Palette.secondary) : .clear)
                        .frame(width: 3, height: 3)
                }
                .foregroundStyle(end ? Palette.buttonForeground : Palette.text)
                .frame(width: 28, height: 28)
                .background(end ? Palette.buttonBackground : .clear, in: Circle())
                .frame(maxWidth: .infinity)
                .background { band(day, inside: inside) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLanguage.current.date(day))
            .accessibilityAddTraits(inside ? .isSelected : [])
        } else {
            Color.clear.frame(maxWidth: .infinity).frame(height: 28)
        }
    }

    /// The days picked share one band, from the middle of the first to the middle of the last.
    @ViewBuilder
    private func band(_ day: Date, inside: Bool) -> some View {
        if inside, let picked, picked.first != picked.last {
            HStack(spacing: 0) {
                (picked.first == day ? Color.clear : Palette.control)
                (picked.last == day ? Color.clear : Palette.control)
            }
            .frame(height: 28)
        }
    }

    /// The first click picks one day; the next one, the days from there to it.
    private func pick(_ day: Date) {
        if let started {
            navigation.filter.days = DayRange(started, day)
            self.started = nil
        } else {
            navigation.filter.days = DayRange(day, day)
            started = day
        }
    }

    private var footer: some View {
        VStack(spacing: Space.small) {
            Hairline()
            HStack(spacing: Space.tight) {
                if let picked {
                    Text(AppLanguage.current.days(picked)).textRole(.secondary, emphasized: true)
                    Text("· " + AppLanguage.transcripts(library.recordings.count { picked.contains($0.startedAt) }))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.secondary)
                    Spacer(minLength: 0)
                    ActionButton(tr("Clear", "지우기"), kind: .quiet, size: Metrics.smallControl) {
                        navigation.filter.days = nil
                        started = nil
                    }
                } else {
                    Text(AppLanguage.current.month(month)).textRole(.secondary, emphasized: true)
                    let shown = DayRange.month(of: month)
                    Text("· " + AppLanguage.transcripts(library.recordings.count { shown.contains($0.startedAt) }))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    Spacer(minLength: 0)
                }
            }
            .lineLimit(1)
            .frame(height: Metrics.smallControl)
            .padding(.horizontal, Space.tight)
        }
    }
}

// MARK: People, meetings, folders

/// One thing to narrow the list by, with how many transcripts it has.
private struct PickItem: Identifiable {
    let id: UUID
    let name: String
    let count: Int
    var person: Person?
}

private struct PeoplePick: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation

    var body: some View {
        var counts: [UUID: Int] = [:]
        for recording in library.recordings {
            for id in Set(recording.attendeeIDs + recording.namedSpeakers) {
                counts[id, default: 0] += 1
            }
        }
        // You are in every meeting, so you are nothing to filter by.
        let items = library.people.filter { !$0.isMe }.map { PickItem(id: $0.id, name: $0.name, count: counts[$0.id] ?? 0, person: $0) }
        return PickList(items: items, prompt: tr("Search names", "이름 검색"), picked: Set(navigation.filter.personIDs)) { id in
            if navigation.filter.personIDs.contains(id) {
                navigation.filter.personIDs.removeAll { $0 == id }
            } else {
                navigation.filter.personIDs.append(id)
            }
        }
    }
}

private struct MeetingPick: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let counts = Dictionary(grouping: library.recordings.compactMap(\.meetingID)) { $0 }.mapValues(\.count)
        let items = library.meetings.map { PickItem(id: $0.id, name: $0.name, count: counts[$0.id] ?? 0) }
        let picked = navigation.filter.meetingID
        return PickList(items: items, prompt: tr("Search meetings", "회의 검색"), picked: Set([picked].compactMap { $0 })) { id in
            navigation.filter.meetingID = picked == id ? nil : id
        }
    }
}

private struct FolderPick: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let counts = Dictionary(grouping: library.recordings.flatMap(\.folderIDs)) { $0 }.mapValues(\.count)
        let items = library.folders.map { PickItem(id: $0.id, name: $0.name, count: counts[$0.id] ?? 0) }
        let picked = navigation.filter.folderID
        return PickList(items: items, prompt: tr("Search folders", "폴더 검색"), picked: Set([picked].compactMap { $0 })) { id in
            navigation.filter.folderID = picked == id ? nil : id
        }
    }
}

/// A search over a list that puts what is used most first, so it stays short to find in however
/// many there are.
private struct PickList: View {
    let items: [PickItem]
    let prompt: String
    let picked: Set<UUID>
    let toggle: (UUID) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let shown = items
            .filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
        VStack(alignment: .leading, spacing: Space.tight) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").textRole(.small).foregroundStyle(Palette.secondary).accessibilityHidden(true)
                TextField(hint: prompt, text: $query).textFieldStyle(.plain).textRole(.secondary)
                    .takesKeyboard($focused)
            }
            .padding(.horizontal, Space.small)
            .frame(height: 26)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Radius.small).strokeBorder(focused ? Palette.outline : Palette.hairline))
            HStack {
                Text(typed.isEmpty ? tr("Most often first", "자주 함께한 순") : tr("Matching “\(typed)”", "“\(typed)” 들어간 것"))
                Spacer()
                Text("\(shown.count)").monospacedDigit()
            }
            .textRole(.small)
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 2)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { item in
                        row(item, typed: typed)
                    }
                }
            }
            .scrollIndicators(.never)
            .overlay {
                if shown.isEmpty {
                    Text(tr("Nothing found", "찾는 게 없어요")).textRole(.secondary).foregroundStyle(Palette.secondary)
                }
            }
        }
    }

    private func row(_ item: PickItem, typed: String) -> some View {
        let on = picked.contains(item.id)
        return HoverRow(radius: Radius.small, selected: false) { toggle(item.id) } content: {
            HStack(spacing: Space.small) {
                if let person = item.person {
                    Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 18, ring: .clear)
                }
                Text(Self.marked(item.name, typed)).textRole(.body).lineLimit(1)
                Spacer(minLength: Space.tight)
                Text("\(item.count)").textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary)
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(on ? Palette.text : .clear)
                    .frame(width: 12)
            }
            .padding(.horizontal, 6)
            .frame(height: Metrics.control)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The name with what was typed in bold.
    static func marked(_ name: String, _ typed: String) -> AttributedString {
        var text = AttributedString(name)
        if !typed.isEmpty, let range = text.range(of: typed, options: .caseInsensitive) {
            text[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}

// MARK: Search suggestions

enum SuggestionKind { case person, meeting, folder }

/// Under the search while a name is typed: the people, meetings and folders by that name, to narrow
/// the list to, and the search of what transcripts say, which Return keeps.
struct SearchSuggestions: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    let typed: String
    /// Takes the search away once a pick narrowed the list.
    let picked: () -> Void

    struct Suggestion: Identifiable {
        let kind: SuggestionKind
        let id: UUID
        let name: String
        let count: Int
    }

    /// Nothing when no name has what was typed in it.
    static func suggestions(_ typed: String, library: Library, filter: TranscriptFilter) -> [Suggestion] {
        guard !typed.isEmpty else {
            return []
        }
        let has = { (name: String) in name.localizedCaseInsensitiveContains(typed) }
        let people = library.people.filter { !$0.isMe && has($0.name) && !filter.personIDs.contains($0.id) }.prefix(3).map { person in
            Suggestion(kind: .person, id: person.id, name: person.name,
                       count: library.recordings.count { $0.attendeeIDs.contains(person.id) || $0.namedSpeakers.contains(person.id) })
        }
        let meetings = library.meetings.filter { has($0.name) && filter.meetingID != $0.id }.prefix(2).map { meeting in
            Suggestion(kind: .meeting, id: meeting.id, name: meeting.name, count: library.recordings.count { $0.meetingID == meeting.id })
        }
        let folders = library.folders.filter { has($0.name) && filter.folderID != $0.id }.prefix(1).map { folder in
            Suggestion(kind: .folder, id: folder.id, name: folder.name, count: library.recordings.count { $0.folderIDs.contains(folder.id) })
        }
        return people + meetings + folders
    }

    /// Room for "Meeting" in English, "회의" in Korean, on one line.
    private static var labelWidth: CGFloat { AppLanguage.current == .korean ? 30 : 50 }

    var body: some View {
        let items = Self.suggestions(typed, library: library, filter: navigation.filter)
        VStack(alignment: .leading, spacing: 0) {
            heading(tr("Narrow to", "거르기"))
            ForEach(items) { item in
                HoverRow(radius: Radius.small, selected: false) { pick(item) } content: {
                    HStack(spacing: Space.small) {
                        Text(kind(item.kind)).textRole(.small).foregroundStyle(Palette.secondary)
                            .frame(width: Self.labelWidth, alignment: .leading)
                        Text(PickList.marked(item.name, typed)).textRole(.body).lineLimit(1)
                        Spacer(minLength: Space.tight)
                        Text("\(item.count)").textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary)
                    }
                    .padding(.horizontal, Space.small)
                    .frame(height: Metrics.control)
                }
            }
            heading(tr("Search", "검색"))
            HStack(spacing: Space.small) {
                Text(tr("Text", "내용")).textRole(.small).foregroundStyle(Palette.secondary).frame(width: Self.labelWidth, alignment: .leading)
                Text(tr("Mentions “\(typed)”", "“\(typed)” 들어간 회의록")).textRole(.body).lineLimit(1)
                Spacer(minLength: Space.tight)
                Image(systemName: "return").textRole(.small).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
        }
        .padding(Space.tight)
        .frame(width: Metrics.list - Metrics.listInset * 2, alignment: .leading)
        .background(Palette.menu, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
    }

    private func heading(_ text: String) -> some View {
        Text(text).textRole(.small).foregroundStyle(Palette.secondary)
            .padding(EdgeInsets(top: 6, leading: 8, bottom: 3, trailing: 8))
    }

    private func kind(_ kind: SuggestionKind) -> String {
        switch kind {
        case .person: tr("Person", "사람")
        case .meeting: tr("Meeting", "회의")
        case .folder: tr("Folder", "폴더")
        }
    }

    private func pick(_ item: Suggestion) {
        switch item.kind {
        case .person: navigation.filter.personIDs.append(item.id)
        case .meeting: navigation.filter.meetingID = item.id
        case .folder: navigation.filter.folderID = item.id
        }
        picked()
    }
}

// MARK: Places in a transcript

/// Every place the search is said in the open transcript, in order, and the one being looked at.
struct FoundPlaces: Equatable {
    struct Place: Equatable {
        /// The line, and which time in that line.
        let line: Int
        let nth: Int
    }

    var text = ""
    var places: [Place] = []
    var current = 0

    /// What a paragraph marks: the words wherever they are said, and the place being looked at.
    var mark: FoundMark? {
        places.isEmpty ? nil : FoundMark(text: text, current: places[min(current, places.count - 1)])
    }

    /// Lines are read trimmed, as a paragraph shows them.
    init(_ text: String = "", in result: MeetingResult? = nil) {
        self.text = text
        guard !text.isEmpty, let result else {
            return
        }
        for (line, segment) in result.segments.enumerated() {
            let count = TextMatch.ranges(of: text, in: segment.text.trimmingCharacters(in: .whitespacesAndNewlines)).count
            places += (0..<count).map { Place(line: line, nth: $0) }
        }
    }

    mutating func step(_ offset: Int) {
        guard !places.isEmpty else {
            return
        }
        current = (current + offset + places.count) % places.count
    }
}

struct FoundMark: Equatable {
    let text: String
    let current: FoundPlaces.Place
}

/// Words a search found, in a paragraph; `current` is the place being looked at.
struct FoundHighlight: TextAttribute {
    let current: Bool
}

/// "견적서 2 / 5 ‹ ›" in a transcript's header while the list is searched for something it says.
struct FindBar: View {
    @Binding var found: FoundPlaces

    var body: some View {
        if !found.places.isEmpty {
            HStack(spacing: 2) {
                Text(found.text)
                    .padding(.horizontal, 2)
                    .background(Palette.found, in: RoundedRectangle(cornerRadius: 3))
                    .lineLimit(1)
                Text("\(found.current + 1) / \(found.places.count)")
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 6)
                    .padding(.trailing, 2)
                ActionButton(tr("Previous", "이전"), systemImage: "chevron.left", kind: .quiet, iconOnly: true, size: 20) {
                    found.step(-1)
                }
                ActionButton(tr("Next", "다음"), systemImage: "chevron.right", kind: .quiet, iconOnly: true, size: 20) {
                    found.step(1)
                }
            }
            .textRole(.secondary)
            .padding(.leading, 10)
            .padding(.trailing, 3)
            .frame(height: 26)
            .background(Palette.tile, in: Capsule())
            .fixedSize()
        }
    }
}

extension View {
    /// Finds the list's search in the transcript, and brings the place being looked at into view:
    /// the first one when the transcript opens.
    func findsPlaces(of search: String, in result: MeetingResult, paragraphs: [TranscriptParagraph],
                     found: Binding<FoundPlaces>, scroll: ScrollViewProxy) -> some View {
        let text = search.trimmingCharacters(in: .whitespaces)
        let lines = result.segments.map(\.text)
        let show = {
            let places = found.wrappedValue.places
            guard !places.isEmpty else {
                return
            }
            let place = places[min(found.wrappedValue.current, places.count - 1)]
            if let paragraph = paragraphs.first(where: { $0.lines.contains(place.line) }) {
                withAnimation(Motion.scroll) {
                    scroll.scrollTo(paragraph.id, anchor: .center)
                }
            }
        }
        let key = FindKey(text: text, lines: lines)
        return onChange(of: key, initial: true) { old, new in
            // The place being looked at stays when the page is left and opened again, or a line is
            // edited: only a new search or another transcript starts from the first place.
            let edited = old != new && old.text == new.text && old.lines.count == new.lines.count
            if old.text != new.text {
                FindKey.spots.removeAll()
            }
            var next = FoundPlaces(text, in: result)
            let kept = edited ? found.wrappedValue.current : FindKey.spots[new.hashValue]
            next.current = min(kept ?? 0, max(next.places.count - 1, 0))
            found.wrappedValue = next
            show()
        }
        .onChange(of: found.wrappedValue.current) {
            FindKey.spots[key.hashValue] = found.wrappedValue.current
            show()
        }
    }
}

private struct FindKey: Hashable {
    let text: String
    let lines: [String]

    /// The place last looked at, by search and transcript (as their hash), for as long as Tact runs.
    @MainActor static var spots: [Int: Int] = [:]
}
