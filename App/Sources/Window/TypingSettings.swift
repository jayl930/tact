import DesignSystem
import SwiftUI

/// Voice typing in Settings: its switch, what it needs from macOS, the key and the language, and a place to
/// try it. Holding a key to talk is learned by doing it once.
struct TypingSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let access = app.accessibility
        row(tr("Voice typing", "음성 입력"),
            note: tr("Hold the key and speak. Your words appear at the cursor in any app.", "키를 누른 채 말하면 커서가 있는 곳에 글로 입력돼요.")) {
            Toggle(tr("Voice typing", "음성 입력"), isOn: Binding(get: { settings.typesByVoice }, set: { on in
                settings.typesByVoice = on
                if on {
                    access.allow()
                }
            }))
            .toggleStyle(PlainSwitch())
        }
        if settings.typesByVoice {
            row(tr("Accessibility", "손쉬운 사용"), note: tr("Lets Tact type into other apps.", "다른 앱에 글을 입력하는 데 필요해요.")) {
                if access.isAllowed {
                    // Where to turn it off again.
                    ActionButton(tr("Allowed", "허용됨"), systemImage: "checkmark") { access.openSettings() }
                        .help(tr("Open System Settings", "시스템 설정 열기"))
                } else {
                    ActionButton(tr("Allow…", "허용…")) { access.allow() }
                }
            }
            row(tr("Key", "키"),
                note: tr("Press twice to keep talking hands-free, then once more to finish. Esc cancels.",
                         "두 번 누르면 손을 떼고 말할 수 있어요. 한 번 더 누르면 입력되고, Esc를 누르면 취소돼요.")) {
                Segmented(selection: $settings.typingKey, options: TypingKey.allCases) { $0.title }
            }
            row(tr("Language", "언어")) {
                PopUpValue(label: tr("Language", "언어"), value: Languages.shown(settings.typingLanguage)) {
                    ForEach(Languages.supported, id: \.self) { code in
                        MenuRow(Languages.choice(code), trailing: code == settings.typingLanguage ? "checkmark" : nil) {
                            settings.typingLanguage = code
                        }
                    }
                }
            }
            // Before that nothing would happen in it.
            if access.isAllowed {
                TypingPractice(key: settings.typingKey)
                    .padding(.vertical, Space.medium)
            }
        }
    }

    /// As the rows of `SettingsPage`.
    private func row(_ title: String, note: String? = nil, @ViewBuilder trailing: () -> some View) -> some View {
        RowFit(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).textRole(.body)
                if let note {
                    Text(note).textRole(.small).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            trailing()
        }
        .padding(.vertical, Space.small)
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// A field to try it in. Voice typing types into it as into any other, and what ends up here is kept nowhere.
private struct TypingPractice: View {
    let key: TypingKey
    @State private var text = ""
    @FocusState private var focused: Bool

    /// Three lines.
    private static let height: CGFloat = 48

    var body: some View {
        let hint = tr("Click here, hold \(key.title) and speak", "여기를 클릭하고 \(key.title) 키를 누른 채 말해 보세요")
        TextEditor(text: $text)
            .textRole(.body)
            .scrollContentBackground(.hidden)
            .focused($focused)
            .accessibilityLabel(hint)
            // TextEditor insets its text by 5 pt; take that back, so it starts where the hint does.
            .padding(.horizontal, -5)
            .frame(height: Self.height)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(hint)
                        .textRole(.body)
                        .foregroundStyle(Palette.secondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Space.medium)
            .padding(.vertical, Space.small)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focusRing(focused)
    }
}
