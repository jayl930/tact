import DesignSystem
import SwiftUI
import TactCore

/// Settings › Replace words: one row per word, "엘엘엠 → LLM", with "+ Add" and a × on each row. Kept
/// as the same text as before (`TermReplacements`, one rule per line), so nothing already written is lost.
struct ReplaceWordsEditor: View {
    @Binding var text: String
    @State private var rows: [Row] = []
    @FocusState private var focus: Field?

    struct Row: Identifiable, Equatable {
        let id = UUID()
        var from: String
        var to: String
    }

    enum Field: Hashable {
        case from(UUID)
        case to(UUID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(tr("Replace words", "단어 바꾸기")).textRole(.section)
                Spacer()
                ActionButton(tr("Add", "추가"), systemImage: "plus", action: add)
            }
            .padding(.bottom, Space.small)
            if rows.isEmpty {
                Text(tr("Fix words a transcript spells its own way, like 엘엘엠 → LLM.",
                        "회의록이 다르게 적는 말을 고쳐요. 예: 엘엘엠 → LLM"))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .frame(minHeight: Metrics.formRow, alignment: .leading)
                    .overlay(alignment: .top) { Hairline() }
            }
            ForEach($rows) { $row in
                line($row)
                    .transition(Motion.reveal)
            }
        }
        .animation(Motion.row, value: rows.map(\.id))
        .onAppear { rows = Self.rows(text) }
        .onChange(of: rows) { _, rows in
            let written = Self.text(rows)
            if written != text {
                text = written
            }
        }
    }

    private func line(_ row: Binding<Row>) -> some View {
        let id = row.wrappedValue.id
        return HStack(spacing: Space.small) {
            field(tr("Heard as", "들린 말"), text: row.from, focus: .from(id)) { focus = .to(id) }
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            field(tr("Write as", "바꿀 말"), text: row.to, focus: .to(id)) {
                // Return in the last row starts the next one.
                if rows.last?.id == id {
                    add()
                } else {
                    focus = nil
                }
            }
            RemoveButton(tr("Remove", "지우기")) {
                rows.removeAll { $0.id == id }
            }
        }
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .top) { Hairline() }
    }

    private func field(_ hint: String, text: Binding<String>, focus field: Field, submit: @escaping () -> Void) -> some View {
        TextField(hint: hint, text: text)
            .textFieldStyle(.plain)
            .textRole(.secondary)
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focused($focus, equals: field)
            .onSubmit(submit)
            .accessibilityLabel(hint)
    }

    private func add() {
        let row = Row(from: "", to: "")
        rows.append(row)
        focus = .from(row.id)
    }

    // MARK: Text

    /// The rules the text holds, in the order they were written.
    static func rows(_ text: String) -> [Row] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            TermReplacements(String(line)).rules.first.map { Row(from: $0.from, to: $0.to) }
        }
    }

    /// One "from → to" line per finished row. A row still missing a side isn't a rule yet: saved, an
    /// empty right side would take the word out of new transcripts.
    static func text(_ rows: [Row]) -> String {
        rows.compactMap { row in
            let from = row.from.trimmingCharacters(in: .whitespaces)
            let to = row.to.trimmingCharacters(in: .whitespaces)
            return from.isEmpty || to.isEmpty ? nil : "\(from) → \(to)"
        }
        .joined(separator: "\n")
    }
}
