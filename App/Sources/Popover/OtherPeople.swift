import DesignSystem
import SwiftUI
import TactCore

/// How many people come to a meeting besides the ones listed, wherever it is shown or picked.
@MainActor
enum OtherPeople {
    static var title: String { tr("Other people", "그 외 참여자") }

    static var help: String {
        tr("How many people were there besides the ones you chose. Auto tells them apart by voice; None expects only the people you chose.",
           "이름을 등록하지 않은 사람이 더 있을 때 몇 명인지 정할 수 있어요. 자동은 목소리로 구분하고, 없음은 선택한 사람만으로 나눠요.")
    }

    /// What stays picked when the list changes to `listed` people: a number makes room for them. Nobody else
    /// is kept even while nobody is listed, where it reads as automatic.
    nonisolated static func kept(_ others: Int?, with listed: Int) -> Int? {
        others == 0 ? 0 : AttendeeLimit.others(others, with: listed)
    }
}

/// Under the people in the picker: − and + go through the same choices as the menu on the Meetings page.
struct OtherPeopleRow: View {
    /// Only in the popover's cards, which can be dragged.
    @Environment(PopoverModel.self) private var model: PopoverModel?
    @Binding var others: Int?
    let listed: Int

    var body: some View {
        HStack(spacing: 4) {
            Text(OtherPeople.title)
                .font(.system(size: 12))
            Spacer(minLength: 8)
            StepButton(symbol: "minus", isOn: next(-1) != nil) { click(-1) }
            Text(AppLanguage.others(shown))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .frame(width: 34)
            StepButton(symbol: "plus", isOn: next(1) != nil) { click(1) }
        }
        .frame(height: 40)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(OtherPeople.title)
        .accessibilityValue(AppLanguage.others(shown))
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
        .help(OtherPeople.help)
    }

    private var shown: Int? { AttendeeLimit.others(others, with: listed) }

    /// The choice that many places on, nil past either end. A choice can be nil itself: automatic.
    private func next(_ step: Int) -> Int?? {
        let choices = AttendeeLimit.othersChoices(with: listed)
        guard let index = choices.firstIndex(of: shown), choices.indices.contains(index + step) else {
            return nil
        }
        return .some(choices[index + step])
    }

    private func click(_ step: Int) {
        // The end of a drag over the button is no click on it.
        if model?.isDragging != true {
            self.step(step)
        }
    }

    private func step(_ step: Int) {
        if let choice = next(step) {
            others = choice
        }
    }
}

private struct StepButton: View {
    let symbol: String
    /// There is a choice that way.
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(hovering && isOn ? Palette.fillHover : Palette.fill, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.pressableIcon)
        .tracksHover($hovering)
        .disabled(!isOn)
        .opacity(isOn ? 1 : 0.35)
    }
}
