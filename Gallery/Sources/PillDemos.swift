import DesignSystem
import SwiftUI

/// Voice typing's pill: it grows out of a dot, takes the size of what it shows next, and closes again. A
/// stand-in: the pill itself, with its bars, belongs to the app.
struct PillDemo: View {
    private enum Step {
        case waiting, coming, changed, leaving
    }

    @State private var step = Step.waiting
    @State private var hasButtons = false
    /// Puts the dot back once the pill has gone.
    @State private var goes: Task<Void, Never>?
    @Environment(\.reducesMotion) private var reduced

    private var isIn: Bool { step == .coming || step == .changed }

    var body: some View {
        Stage(title: tr("Out of a dot, to another size and away", "점에서 커지고, 크기가 바뀌고, 사라져요"),
              part: "Motion.pillIn · pillShow · pillSize · pillPart · pillOut") {
            HStack(spacing: Space.medium) {
                PlayButton(label: isIn ? tr("Send it away", "내보내기") : tr("Bring it in", "들여오기")) { isIn ? leave() : come() }
                PlayButton(label: tr("Another size", "다른 크기"), symbol: "arrow.left.and.right") { change() }
                    .disabled(!isIn)
                pill
                    .frame(width: 200, height: 60)
            }
        }
    }

    private var pill: some View {
        let isSmall = !isIn && !reduced
        return Capsule()
            .fill(Palette.on)
            .overlay {
                if hasButtons {
                    HStack {
                        Image(systemName: "xmark")
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark")
                    }
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Palette.background)
                    .padding(.horizontal, 12)
                    .frame(width: 128)
                    .transition(Motion.pillPart)
                }
            }
            .clipShape(Capsule())
            .frame(width: isSmall ? 28 : hasButtons ? 128 : 68, height: hasButtons && step != .waiting ? 32 : 28)
            .scaleEffect(step == .waiting && !reduced ? 0.6 : 1)
            .animation(step == .coming ? Motion.pillIn : step == .changed ? Motion.pillSize : Motion.pillOut, value: [isIn, hasButtons])
            .opacity(isIn ? 1 : 0)
            .animation(isIn ? Motion.pillShow : Motion.pillOut, value: isIn)
    }

    private func come() {
        goes?.cancel()
        step = .coming
    }

    private func change() {
        step = .changed
        hasButtons.toggle()
    }

    /// As in the app: once it has faded, the dot is back for the next time, with nothing on its way.
    private func leave() {
        step = .leaving
        goes = Task {
            try? await Task.sleep(for: .seconds(Motion.pillOutSeconds))
            guard !Task.isCancelled else {
                return
            }
            var atOnce = Transaction()
            atOnce.disablesAnimations = true
            withTransaction(atOnce) {
                step = .waiting
                hasButtons = false
            }
        }
    }
}
