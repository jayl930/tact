import DesignSystem
import SwiftUI
import TactCore

/// The services that can write a summary, and that each meeting can have its own.
struct IntroPlugins: View {
    /// The one that needs the most setting up comes last.
    private var kinds: [Plugin.Kind] { Plugin.Kind.allCases.filter { $0 != .api } + [.api] }

    var body: some View {
        IntroPage(title: tr("Get a summary too", "요약도 받아 보세요"),
                  note: tr("Sends your transcript to a service you connect. Nothing is sent until you add a plugin.",
                           "선택한 서비스로 대화 내용을 보내 요약을 만들어요. 플러그인을 추가하기 전에는 아무것도 전송하지 않아요.")) {
            HStack(spacing: IntroMetrics.beside) {
                services
                // The stage is behind the examples, so it is never lower than they are.
                examples.background { IntroStage { _ in EmptyView() } }
            }
            IntroWords(text: Text(tr("Add plugins anytime from Plugins in the sidebar.", "설정이 끝나면 사이드바 › 플러그인에서 추가할 수 있어요.")))
                .padding(.top, Space.standard)
        }
    }

    private var services: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(kinds, id: \.self) { kind in
                if kind != kinds.first {
                    Hairline()
                }
                HStack(spacing: Space.standard) {
                    PluginMark(name: kind.title, kind: kind, size: 36)
                    IntroText(title: kind.title, note: kind.note)
                }
                .padding(.vertical, Space.small)
                .frame(maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Different for each meeting", "회의마다 다르게")).font(.system(size: 14, weight: .semibold))
            example(Someone.weekly, .codex, .whenReady, tr("Summarizes once title and names are set.", "제목과 참여자 이름이 정해지면 요약해요."))
            example(tr("Customer call", "고객 미팅"), .alli, .immediately,
                    tr("Summarizes as soon as transcription finishes.", "변환이 끝나면 바로 요약해요."))
            example(tr("Hiring sync", "채용 회의"), .codex, .manual, tr("Summarizes only when you click Summarize.", "요약 버튼을 직접 누를 때만 요약해요."))
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 20, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func example(_ meeting: String, _ kind: Plugin.Kind, _ auto: SummaryAuto, _ meaning: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Text(meeting).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                PluginMark(name: kind.title, kind: kind, size: 18)
                Text(kind.title).fontWeight(.medium).textRole(.secondary).fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(auto.title(.current)).textRole(.secondary, emphasized: true).fixedSize()
                IntroWords(text: Text(meaning))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Palette.popoverEdge))
        .accessibilityElement(children: .combine)
    }
}
