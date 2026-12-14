import DesignSystem
import SwiftUI

/// Something new before it exists: a row at the top of a list with its name field ready to type.
/// Return with a name makes it; Esc, or leaving the field empty, leaves nothing behind, so the list
/// and the sidebar count only change once there is a name.
struct DraftRow<Leading: View>: View {
    let prompt: String
    /// Where the name starts, so it lines up with the rows below.
    var inset: CGFloat = 8
    var spacing: CGFloat = 10
    let create: (String) -> Void
    /// Why a name can't be used, or nil when it can.
    var problem: (String) -> String? = { _ in nil }
    let cancel: () -> Void
    @ViewBuilder let leading: () -> Leading
    @State private var name = ""
    @State private var refused: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: spacing) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                TextField(prompt, text: $name, prompt: Text(prompt).foregroundStyle(Palette.secondary))
                    .textFieldStyle(.plain)
                    .textRole(.section)
                    .focused($focused)
                    .onSubmit(submit)
                    .onExitCommand(perform: cancel)
                if let refused {
                    Text(refused).textRole(.small).foregroundStyle(Palette.warning).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, inset)
        .padding(.trailing, 8)
        .frame(height: Metrics.twoLineRow)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.row))
        .onAppear { focused = true }
        .onChange(of: name) { refused = nil }
        .onChange(of: focused) { _, now in
            if !now, trimmed.isEmpty {
                cancel()
            }
        }
        .transition(Motion.reveal)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func submit() {
        guard !trimmed.isEmpty else {
            cancel()
            return
        }
        if let problem = problem(trimmed) {
            refused = problem
            focused = true
            return
        }
        create(trimmed)
    }
}
