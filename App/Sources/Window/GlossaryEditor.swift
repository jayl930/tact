import DesignSystem
import SwiftUI
import TactCore

/// Settings › Glossary: one row per word, with what transcripts heard it as under it and a × to forget
/// it. Words mostly come from corrections in a transcript; + in the page's header adds one by hand.
struct GlossaryEditor: View {
    @Binding var glossary: Glossary
    /// Goes up each time + in the page's header is pressed.
    let addRequest: Int
    @State private var adding = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("Transcripts and summaries write these words as shown.", "받아쓸 때와 요약할 때 이 표기로 맞춰요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .padding(.bottom, Space.small)
            if adding {
                DraftRow(prompt: tr("Word", "단어"), inset: 0, create: { word in
                    glossary.add(word)
                    adding = false
                }, cancel: { adding = false }) {
                    EmptyView()
                }
                .padding(.bottom, Space.small)
            }
            if glossary.isEmpty, !adding {
                empty
            }
            ForEach(glossary.entries) { entry in
                row(entry)
                    .transition(Motion.reveal)
            }
            Text(tr("Auto-synced names from People", "사람 명단은 따로 추가하지 않아도 자동으로 인식합니다."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, minHeight: Metrics.formRow, alignment: .leading)
                .overlay(alignment: .top) { Hairline() }
                .overlay(alignment: .bottom) { Hairline() }
        }
        .animation(Motion.row, value: glossary.words)
        .onChange(of: addRequest) { adding = true }
    }

    private var empty: some View {
        VStack(spacing: Space.small) {
            Text(tr("No words yet", "아직 단어가 없어요"))
                .textRole(.body, emphasized: true)
            Text(tr("Correct a word in a transcript and Tact asks whether to remember it.",
                    "회의록에서 단어를 고치면 기억할지 물어볼게요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
            ActionButton(tr("Add word", "직접 추가")) { adding = true }
                .padding(.top, Space.tight)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xlarge)
        .overlay(alignment: .top) { Hairline() }
    }

    private func row(_ entry: Glossary.Entry) -> some View {
        HStack(spacing: Space.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.word).textRole(.body, emphasized: true)
                if !entry.heard.isEmpty {
                    Text(tr("Heard as: ", "들린 말: ") + entry.heard.joined(separator: " · "))
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            RemoveButton(tr("Remove", "지우기")) { glossary.remove(entry.word) }
        }
        .padding(.vertical, Space.tight)
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .top) { Hairline() }
    }
}
