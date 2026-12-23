import DesignSystem
import SwiftUI
import TactCore

/// A panel in the middle of a page, over the page dimmed: a title with ×, its content, and maybe a
/// footer. Esc, × and a click beside it close it.
struct PagePanel<Content: View, Footer: View>: View {
    let title: String
    var width: CGFloat = 480
    let close: () -> Void
    @ViewBuilder let content: (CGFloat) -> Content
    @ViewBuilder let footer: () -> Footer
    @Environment(\.colorScheme) private var scheme

    /// The header's height, and the room kept above and below the panel.
    private static var headerHeight: CGFloat { 48 }
    private static var margin: CGFloat { 32 }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Button(action: close) {
                    Color.black.opacity(scheme == .dark ? 0.45 : 0.2).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
                // What is left for the content once the header and the margins are taken.
                panel(room: max(80, proxy.size.height - Self.headerHeight - Self.margin * 2 - 64))
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, 64)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func panel(room: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.small) {
                Text(title)
                    .textRole(.section)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.small)
                ActionButton(tr("Close", "닫기"), systemImage: "xmark", kind: .quiet, iconOnly: true, action: close)
            }
            .padding(.leading, Space.standard)
            .padding(.trailing, Space.small)
            .frame(height: Self.headerHeight)
            Hairline()
            content(room)
            footer()
        }
        .frame(maxWidth: width)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: Radius.card))
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .background {
            Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }
}

extension PagePanel where Footer == EmptyView {
    init(title: String, close: @escaping () -> Void, @ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.init(title: title, close: close, content: content) { EmptyView() }
    }
}

/// What a plugin's last test brought back: the summary of the sample meeting as it will look in a
/// transcript, or what the server said when it failed. The same for every kind of plugin.
struct PluginTestResult: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    let close: () -> Void

    private var test: PluginRunner.Test? { runner.tests[plugin.id] }

    var body: some View {
        PagePanel(title: tr("Test result", "테스트 결과"), close: close) { room in
            // As tall as the answer, up to the room there is; then it scrolls.
            ScrollView { answer }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: min(room - 60, 440))
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            Hairline()
            HStack(spacing: Space.small) {
                status
                Spacer(minLength: Space.small)
                ActionButton(tr("Close", "닫기"), kind: .primary, action: close)
            }
            .padding(.leading, Space.standard)
            .padding(.trailing, Space.medium)
            .frame(height: 56)
        }
    }

    @ViewBuilder private var answer: some View {
        Group {
            switch test {
            case .passed(let summary):
                SummaryText(text: summary)
            case .failed(let failure):
                Text(failure.detail ?? failure.title)
                    .font(.system(size: TextRole.secondary.size, design: .monospaced))
                    .lineSpacing(2)
                    .textSelection(.enabled)
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.standard)
        .padding(.vertical, Space.medium)
    }

    @ViewBuilder private var status: some View {
        switch test {
        case .failed(let failure):
            Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.warning)
                .accessibilityHidden(true)
            Text(failure.title)
                .textRole(.body, emphasized: true)
                .foregroundStyle(Palette.warning)
                .lineLimit(1)
        default:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Palette.on)
                .accessibilityHidden(true)
            Text(tr("Test passed", "테스트 통과"))
                .textRole(.body, emphasized: true)
                .lineLimit(1)
            Text(note)
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
    }

    /// "Took 3 s · Sent a sample meeting".
    private var note: String {
        let sent = tr("Sent a sample meeting", "샘플 회의로 보냈어요")
        guard let took = runner.testTook[plugin.id] else {
            return sent
        }
        let seconds = PluginTestBar.seconds(took)
        return tr("Took \(seconds) · ", "\(seconds) 걸림 · ") + sent
    }
}
