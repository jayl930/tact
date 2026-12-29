import DesignSystem
import SwiftUI
import TactCore

/// One setting of a meeting's card, as its button shows it: a click goes to the next value in a short list,
/// round and round. The label is read out by VoiceOver and shown in the tooltip.
@MainActor
struct CardSetting {
    let kind: PopoverModel.TileKind
    /// nil on the card of a new meeting.
    let meeting: Meeting?
    let label: String
    let value: String
    let count: Int

    func next(in model: PopoverModel, _ actions: AppActions) {
        // The end of a drag over the button is no click on it.
        guard !model.isDragging else {
            return
        }
        if count > 1 {
            model.step(kind)
        } else if kind == .folder {
            actions.addFolder()
        }
    }

    func tooltip(changed: Bool) -> String {
        let always = label + "\n" + hint
        return changed ? always + "\n" + tr("Applies to this recording only. Your meeting defaults won't change.",
                                          "이번 녹음에만 적용돼요. 기본 회의 설정은 바뀌지 않아요.") : always
    }

    private var hint: String {
        switch kind {
        case .mode: tr("Click for the next mode", "눌러서 다음 방식으로 변경")
        case .language: tr("Click for the next language", "눌러서 다음 언어로 변경")
        // A long folder name is cut off on the button.
        case .folder: value + (count > 1 ? tr(" · Click for the next folder", " · 눌러서 다음 위치로 변경")
                                   : tr(" · Click to add a folder", " · 눌러서 폴더 추가"))
        }
    }
}

/// What VoiceOver says of a setting's button, and its way to the next value and the one before.
private struct SettingAccess: ViewModifier {
    @Environment(PopoverModel.self) private var model
    let setting: CardSetting

    func body(content: Content) -> some View {
        content
            .accessibilityLabel("\(setting.label): \(setting.value)")
            .accessibilityHint(setting.count > 1 ? tr("Click for the next option", "눌러서 다음 항목으로 변경") : tr("Add folder", "폴더 추가"))
            .accessibilityAdjustableAction { direction in
                model.cycle(setting.kind, by: direction == .increment ? 1 : -1)
            }
    }
}

/// A setting on the open card: a small icon instead of a label, over a value that slides in when it changes.
struct SettingButton: View {
    @Environment(PopoverModel.self) private var model
    @Environment(\.appActions) private var actions
    let setting: CardSetting
    @State private var hovering = false

    var body: some View {
        let changed = model.isChangedForNow(setting.kind, of: setting.meeting)
        let shape = RoundedRectangle(cornerRadius: 8)
        Button { setting.next(in: model, actions) } label: {
            SettingFace(icon: setting.kind.icon, value: setting.value, changed: changed,
                        fill: hovering ? Palette.fillHover : Palette.fill)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .reportsHover(to: $hovering)
        .help(setting.tooltip(changed: changed))
        .modifier(SettingAccess(setting: setting))
    }
}

/// Where the running recording is saved, at the end of the people's line on its folded card. It works like
/// the third setting before a recording.
struct FolderChip: View {
    private static let maxWidth: CGFloat = 132
    private static let iconWidth: CGFloat = 15
    private static let spacing: CGFloat = 5
    /// How far the background reaches past the icon and the name.
    private static let reach: CGFloat = 8

    @Environment(PopoverModel.self) private var model
    @Environment(\.appActions) private var actions
    @Environment(\.reducesMotion) private var reduced
    let setting: CardSetting
    @State private var hovering = false

    var body: some View {
        Button { setting.next(in: model, actions) } label: {
            // The name has all the room there is, not only the new one's: the old one would be cut short as
            // it slides out. Both end at the same edge, so neither jumps.
            ZStack(alignment: .trailing) {
                target
                SlidingText(setting.value, alignment: .trailing)
                    .padding(.leading, Self.iconWidth + Self.spacing)
                    .allowsHitTesting(false)
            }
            .font(.system(size: 12))
            .hoverTint(hovering, rest: Palette.secondary, over: Palette.text)
            .frame(maxWidth: Self.maxWidth, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .modifier(SettingAccess(setting: setting))
        // Adding a folder closes the popover under a still pointer, which reports no exit.
        .onChange(of: model.isOpen) { hovering = false }
    }

    /// What the pointer meets: the icon and the room the name takes, no wider than they are.
    private var target: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        return HStack(spacing: Self.spacing) {
            Image(systemName: setting.kind.icon)
                .font(.system(size: 11))
                .frame(width: Self.iconWidth)
            Text(setting.value)
                .lineLimit(1)
                .hidden()
        }
        .padding(.horizontal, Self.reach)
        .frame(height: 24)
        .background(hovering ? Palette.fillHover : Color.clear, in: shape)
        .contentShape(shape)
        .reportsHover(to: $hovering)
        .help(setting.tooltip(changed: model.isChangedForNow(setting.kind, of: setting.meeting)))
        .padding(.horizontal, -Self.reach)
        // The icon goes along to where the new name begins, but not with Reduce Motion.
        .transaction(value: setting.value) { change in
            if reduced {
                change.animation = nil
            }
        }
    }
}
