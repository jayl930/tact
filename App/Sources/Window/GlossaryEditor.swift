import DesignSystem
import SwiftUI
import TactCore

/// Settings › Glossary: one row per word, with what transcripts heard it as under it and a × to forget
/// it. Words mostly come from corrections in a transcript; + in the page's header adds one by hand.
struct GlossaryEditor: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Deletions.self) private var deletions
    @Binding var glossary: Glossary
    /// Goes up each time + in the page's header is pressed.
    let addRequest: Int
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("Transcripts and summaries will use these exact spellings.", "음성 변환과 요약 시 여기에 등록한 표기를 우선 적용해요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .padding(.bottom, Space.small)
            if adding {
                DraftRow(prompt: tr("Word", "단어"), inset: 12, create: { word in
                    glossary.add(word)
                    adding = false
                }, cancel: { adding = false }, leading: { EmptyView() })
                .padding(.bottom, Space.small)
            }
            if glossary.isEmpty, !adding {
                empty
            }
            ForEach(glossary.entries) { entry in
                row(entry)
                    .transition(Motion.reveal)
            }
            Text(tr("Names from People are included automatically.", "‘사람’에 등록된 이름은 따로 추가하지 않아도 자동으로 인식해요."))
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
            Text(tr("When you correct a word in a transcript, Tact will ask if you want to save it.",
                    "대화에서 단어를 수정하면 단어장에 추가할지 물어봐요."))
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
            RemoveButton(tr("Remove", "제거")) { deletions.delete(entry, from: settings) }
        }
        .padding(.vertical, Space.tight)
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .top) { Hairline() }
    }
}
