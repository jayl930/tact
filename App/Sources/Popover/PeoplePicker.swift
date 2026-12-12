import DesignSystem
import SwiftUI
import TactCore

/// Optional attendees for a new meeting: search, group chips, avatar toggles.
struct PeoplePicker: View {
    @Environment(PopoverModel.self) private var model
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                TextField(tr("Search people or groups", "사람이나 그룹 검색"), text: $model.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))

            if !groups.isEmpty {
                FlowRow(groups) { group in
                    let all = group.memberIDs.allSatisfy(model.newAttendees.contains)
                    Button(group.name) { toggle(group.memberIDs, on: !all) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .foregroundStyle(all ? Palette.background : Palette.text)
                        .background(all ? Palette.on : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(all ? Palette.on : Palette.off))
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 8) {
                ForEach(people) { person in
                    let on = model.newAttendees.contains(person.id)
                    Button { toggle([person.id], on: !on) } label: {
                        VStack(spacing: 4) {
                            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 30, ring: Palette.tile)
                                .overlay(Circle().inset(by: -4).strokeBorder(on ? Palette.on : .clear, lineWidth: 2))
                            Text(person.name)
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .opacity(on ? 1 : 0.55)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }

            HStack {
                Text(model.newAttendees.isEmpty ? tr("Skip to match against everyone", "비워 두면 모두와 비교합니다") : tr("\(model.newAttendees.count) selected", "\(model.newAttendees.count)명 선택"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                Spacer()
                Button(tr("Done", "완료")) { model.pickerShown = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .foregroundStyle(Palette.buttonForeground)
                    .background(Palette.buttonBackground, in: Capsule())
            }
        }
        .padding(12)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10))
        .padding(.top, -4)
    }

    private var query: String { model.search.trimmingCharacters(in: .whitespaces) }

    private var people: [Person] {
        library.people.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var groups: [PersonGroup] {
        library.groups.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func toggle(_ ids: [UUID], on: Bool) {
        var set = Set(model.newAttendees)
        if on {
            set.formUnion(ids)
        } else {
            set.subtract(ids)
        }
        model.newAttendees = library.people.map(\.id).filter(set.contains)
    }
}

/// Wraps items onto new lines.
struct FlowRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items) { content($0) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for (index, point) in rows.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxWidth = max(maxWidth, x - spacing)
        }
        return (points, maxWidth, y + rowHeight)
    }
}
