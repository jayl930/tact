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
                // Added by hand there are steps to read first, and System Settings would cover them.
                if on, !access.isAddedByHand {
                    access.allow()
                }
            }))
            .toggleStyle(PlainSwitch())
        }
        if settings.typesByVoice {
            permission(access)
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

    /// Named for what it is for: what System Settings calls it changes with macOS.
    private func permission(_ access: AccessibilityAccess) -> some View {
        let steps = stepsToAllow(access)
        let note = steps.isEmpty ? tr("Lets Tact type into other apps.", "다른 앱에 글을 입력하는 데 필요해요.")
            : tr("Tact uses it only to notice your key and to type your words.", "키를 인식하고 글을 입력하는 데만 사용해요.")
        return row(tr("Permission to type", "입력 권한"), note: note, steps: steps) {
            if access.isAllowed {
                // Where to turn it off again.
                ActionButton(tr("Allowed", "허용됨"), systemImage: "checkmark") { access.openSettings() }
                    .help(tr("Open System Settings", "시스템 설정 열기"))
            } else {
                ActionButton(tr("Allow…", "허용…")) { access.allow() }
            }
        }
    }

    /// What to do in System Settings, where macOS doesn't lead through it. Empty once it is allowed.
    private func stepsToAllow(_ access: AccessibilityAccess) -> [String] {
        guard access.isAddedByHand, !access.isAllowed else {
            return []
        }
        return [
            access.reach == .someApps
                ? tr("Tact is allowed in some apps only. Select it in the list, remove it with −, then add it again with +.",
                     "일부 앱에만 허용되어 있어요. 목록에서 Tact를 −로 제거하고 +로 다시 추가해 주세요.")
                : tr("Click + and select Tact under Recently Requested.", "+를 누르고 ‘최근 요청’에서 Tact를 선택해 주세요."),
            tr("Select Override System Protections. Choose Apps is not enough for voice typing.",
               "‘시스템 보호 기능 오버라이드’를 선택해 주세요. ‘앱 선택’으로는 입력할 수 없어요."),
            tr("Confirm what macOS shows and enter your Mac's password.", "macOS 안내를 확인하고 Mac 암호를 입력해 주세요."),
        ]
    }

    /// As the rows of `SettingsPage`, with room for steps under the name and the control.
    private func row(_ title: String, note: String? = nil, steps: [String] = [],
                     @ViewBuilder trailing: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.small) {
            RowFit(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).textRole(.body)
                    if let note {
                        Text(note).textRole(.small).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                trailing()
            }
            if !steps.isEmpty {
                numbered(steps)
            }
        }
        .padding(.vertical, Space.small)
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func numbered(_ steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Space.tight) {
                    // A column of its own, so that a second line starts where the first does.
                    Text(verbatim: "\(index + 1)").monospacedDigit().frame(width: 12, alignment: .leading)
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .accessibilityElement(children: .combine)
            }
        }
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
