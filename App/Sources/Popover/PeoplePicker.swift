import DesignSystem
import SwiftUI
import TactCore

/// Who is in a meeting: people or whole groups to toggle. The panel keeps its size whatever is
/// searched for, so nothing below it moves. Whoever is picked glides to the front, in the order
/// they were picked, so they are easy to find again to unpick.
struct PeoplePicker: View {
    private enum Tab: CaseIterable {
        case people, groups
    }

    @Environment(Library.self) private var library
    @Binding var ids: [UUID]
    /// How many come besides them, as `Meeting.others`.
    @Binding var others: Int?
    /// Inside the popover's card, which is its box, shows who is picked and has its own Done.
    var inCard = false
    /// Under People and Groups: darker or lighter than what the picker lies on.
    var track = Palette.background
    let done: () -> Void
    @State private var tab = Tab.people
    @State private var search = ""

    var body: some View {
        Group {
            if inCard {
                VStack(alignment: .leading, spacing: 0) {
                    searchField
                    tabs
                        .padding(.top, 2)
                        .padding(.bottom, 8)
                    list
                    otherPeople
                        .padding(.top, 6)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    searchField
                        .padding(.horizontal, 9)
                        .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
                    tabs
                    list
                    otherPeople
                    footer
                }
                .padding(12)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        // Moves as one piece: the count at the bottom would land ahead of the box.
        .geometryGroup()
        .foregroundStyle(Palette.text)
    }

    private var searchField: some View {
        let limit = inCard && search.isEmpty ? AttendeeHint.limit(ids.count) : nil
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
            // Beside the limit there is no room for more than the one word.
            TextField(hint: limit == nil ? searchHint : tr("Search", "검색"), text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onSubmit(pickFirst)
                // The popover takes Esc itself. One that ends a composition comes here after it, and closes nothing.
                .onExitCommand(perform: inCard ? nil : done)
                .accessibilityLabel(searchHint)
            if let limit {
                Text(limit)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(height: 28)
    }

    private var searchHint: String {
        tab == .people ? tr("Search people", "사람 검색") : tr("Search groups", "그룹 검색")
    }

    private var tabs: some View {
        Segmented(
            selection: $tab,
            options: Tab.allCases,
            track: track,
            thumb: Palette.control,
            height: 22,
            fontSize: 11.5,
            fills: true
        ) {
            switch $0 {
            case .people: tr("People", "사람") + " \(people.count)"
            case .groups: tr("Groups", "그룹") + (library.groups.isEmpty ? "" : " \(library.groups.count)")
            }
        }
    }

    /// Two rows and their names. More scroll, without a scroll bar.
    private var list: some View {
        ScrollView {
            switch tab {
            case .people: peopleGrid
            case .groups: groupGrid
            }
        }
        .scrollIndicators(.never)
        .frame(height: 132)
        .padding(.horizontal, -6)
        .id(tab)
    }

    /// On both tabs and while searching.
    private var otherPeople: some View {
        VStack(spacing: 0) {
            Hairline()
            OtherPeopleRow(others: $others, listed: ids.count)
        }
    }

    private var footer: some View {
        HStack {
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(ids.count > AttendeeLimit.comfortable ? Palette.text : Palette.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            DoneButton(action: done)
        }
    }

    /// Everyone but the user, who is in every meeting.
    private var people: [Person] { library.peopleByRecentMeeting.filter { !$0.isMe } }

    private var hint: String {
        if ids.isEmpty {
            return tr("Skip to match against everyone", "미선택 시 전체에서 자동 인식해요")
        }
        return AttendeeHint.limit(ids.count) ?? tr("\(ids.count) selected", "\(ids.count)명 선택")
    }

    @ViewBuilder
    private var peopleGrid: some View {
        let people = shownPeople
        if people.isEmpty {
            empty(self.people.isEmpty ? tr("Add people in Tact first", "Tact에서 사람을 먼저 추가해 주세요") : tr("No match", "결과 없음"))
        } else {
            grid(columns: 4) {
                ForEach(people) { person in
                    cell(person.name, members: [person.id]) {
                        Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 30, ring: .clear)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var groupGrid: some View {
        let groups = shownGroups
        if groups.isEmpty {
            empty(library.groups.isEmpty ? tr("No groups yet", "아직 그룹이 없어요") : tr("No match", "결과 없음"))
        } else {
            grid(columns: 3) {
                ForEach(groups) { group in
                    cell(group.name, members: members(of: group)) {
                        GroupIcon(size: 30)
                    }
                }
            }
        }
    }

    private var shownPeople: [Person] { pickedFirst(people.filter { matches($0.name) }) { [$0.id] } }
    private var shownGroups: [PersonGroup] { pickedFirst(library.groups.filter { matches($0.name) }, members: members) }

    /// The picked ones first, in the order they were picked (the order of `ids`), then the rest as
    /// they were.
    private func pickedFirst<Item>(_ items: [Item], members: (Item) -> [UUID]) -> [Item] {
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }) { first, _ in first }
        let picked = items.compactMap { item -> (Item, Int)? in
            let wanted = members(item)
            guard !wanted.isEmpty, wanted.allSatisfy({ rank[$0] != nil }) else {
                return nil
            }
            return (item, wanted.compactMap { rank[$0] }.max() ?? 0)
        }
        let first = picked.sorted { $0.1 < $1.1 }.map(\.0)
        let rest = items.filter { item in
            let wanted = members(item)
            return wanted.isEmpty || !wanted.allSatisfy { rank[$0] != nil }
        }
        return first + rest
    }

    private func matches(_ name: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private func members(of group: PersonGroup) -> [UUID] {
        library.members(of: group).filter { !$0.isMe }.map(\.id)
    }

    /// Return picks the first one shown that isn't picked yet, or unpicks the first when all are, then starts the
    /// next search.
    private func pickFirst() {
        guard !search.trimmingCharacters(in: .whitespaces).isEmpty else {
            return
        }
        let shown: [[UUID]] = switch tab {
        case .people: shownPeople.map { [$0.id] }
        case .groups: shownGroups.map(members).filter { !$0.isEmpty }
        }
        let isPicked = { (members: [UUID]) in members.allSatisfy(ids.contains) }
        guard let found = shown.first(where: { !isPicked($0) }) ?? shown.first else {
            return
        }
        let on = isPicked(found)
        if on || AttendeeLimit.fits(found, with: ids) {
            toggle(found, on: !on)
            search = ""
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 132)
    }

    private func grid(columns: Int, @ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 12, content: content)
            .padding(.horizontal, 6)
            .padding(.top, 4)
    }

    /// One person, or a group that stands for all its members.
    private func cell(_ name: String, members: [UUID], @ViewBuilder icon: () -> some View) -> some View {
        let on = !members.isEmpty && members.allSatisfy(ids.contains)
        let blocked = !on && !AttendeeLimit.fits(members, with: ids)
        return Button { toggle(members, on: !on) } label: {
            VStack(spacing: 9) {
                icon()
                    .overlay(Circle().inset(by: -3.5).strokeBorder(on ? Palette.on : .clear, lineWidth: 1.5))
                Text(name)
                    .font(.system(size: 11))
                    .lineLimit(1)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .opacity(on ? 1 : blocked ? 0.25 : 0.6)
        }
        .buttonStyle(.plain)
        .disabled(blocked || members.isEmpty)
        .help(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Keeps the order people were picked in; anyone deleted since drops off.
    private func toggle(_ members: [UUID], on: Bool) {
        let known = Set(people.map(\.id))
        let kept = ids.filter { known.contains($0) && (on || !members.contains($0)) }
        let added = on ? members.filter { !kept.contains($0) } : []
        // With Reduce Motion they take their places at once.
        withAnimation(Motion.reorder) {
            ids = kept + added
        }
    }
}

/// Closes the people picker.
struct DoneButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(tr("Done", "완료"))
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 24)
                .foregroundStyle(Palette.buttonForeground)
                .background(Palette.buttonBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
enum AttendeeHint {
    /// Says so when there are many people, and when no more can be added.
    static func limit(_ count: Int) -> String? {
        let most = AttendeeLimit.maximum
        if count >= most {
            return tr("Up to \(most) people", "최대 \(most)명까지 선택할 수 있어요")
        }
        if count > AttendeeLimit.comfortable {
            return tr("\(count) of \(most) · fewer is more accurate", "\(count)/\(most)명 · 적을수록 더 정확해요")
        }
        return nil
    }
}

/// Wraps items onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for (index, point) in rows.points.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                proposal: ProposedViewSize(rows.sizes[index])
            )
        }
    }

    private struct Arrangement {
        var points: [CGPoint]
        var sizes: [CGSize]
        var width: CGFloat
        var height: CGFloat
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        var points: [CGPoint] = []
        var sizes: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxWidth: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                // Wider than a whole line, a very long name say: it has to truncate.
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            sizes.append(size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxWidth = max(maxWidth, x - spacing)
        }
        return Arrangement(points: points, sizes: sizes, width: maxWidth, height: y + rowHeight)
    }
}
