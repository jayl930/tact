import DesignSystem
import SwiftUI

/// Every row of `Motion.Timing`: its name, how long it takes, its curve, and a dot that crosses a track
/// with that timing. Under them the times Tact waits, `Motion.Wait`, which are not played.
struct TimingTable: View {
    /// Raised by Play all: every dot goes to its other end.
    @State private var round = 0

    var body: some View {
        let count = Motion.Timing.allCases.count
        VStack(alignment: .leading, spacing: Space.medium) {
            HStack(spacing: Space.medium) {
                PlayButton(label: tr("Play all", "모두 재생")) { round += 1 }
                Text(tr("Play all \(count). A dot crosses its track with the row's own timing.",
                        "\(count)개 모두 재생. 점이 그 행의 타이밍으로 트랙을 건너가요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
            }
            VStack(spacing: 0) {
                ForEach(Motion.Timing.allCases, id: \.self) { timing in
                    TimingRow(timing: timing, round: round)
                    Palette.hairline.frame(height: 1)
                }
            }
            Text(tr("Waits: timed, not played", "기다리는 시간: 재생하지 않고 재기만 해요"))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.top, Space.small)
            VStack(spacing: 0) {
                ForEach(Motion.Wait.allCases, id: \.self) { wait in
                    TableLine(name: wait.name, seconds: wait.seconds) {
                        Text(wait.stretches
                            ? tr("longer in a slower run", "느리게 재생하면 함께 길어져요")
                            : tr("real time at any speed", "어느 속도에서나 실제 시간이에요"))
                            .textRole(.secondary)
                            .foregroundStyle(Palette.secondary)
                        Spacer(minLength: 0)
                    }
                    Palette.hairline.frame(height: 1)
                }
            }
        }
    }
}

private struct TimingRow: View {
    let timing: Motion.Timing
    let round: Int
    @State private var atEnd = false
    private static let dot: CGFloat = 10

    var body: some View {
        TableLine(name: timing.name, seconds: timing.seconds) {
            Text(timing.curve.title + extra)
                .font(.system(size: TextRole.secondary.size, design: .monospaced))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .frame(width: 200, alignment: .leading)
            track
            PlayButton(label: tr("Play \(timing.name)", "\(timing.name) 재생")) { atEnd.toggle() }
        }
        .onChange(of: round) { atEnd.toggle() }
    }

    private var extra: String {
        if timing.delay > 0 {
            return String(format: tr(", after %.2f s", ", %.2f초 뒤"), timing.delay)
        }
        return timing.repeats ? tr(", repeats", ", 반복") : ""
    }

    private var track: some View {
        GeometryReader { space in
            Capsule()
                .fill(Palette.track)
                .frame(height: 2)
                .frame(maxHeight: .infinity)
            Circle()
                .fill(Palette.on)
                .frame(width: Self.dot, height: Self.dot)
                .offset(x: atEnd ? space.size.width - Self.dot : 0)
                .animation(timing.animation, value: atEnd)
        }
        .frame(height: Self.dot)
    }
}

/// One line of the table: the name and the seconds, then what the row has to show.
private struct TableLine<Content: View>: View {
    let name: String
    let seconds: Double
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.standard) {
            Text(name)
                .font(.system(size: TextRole.body.size, design: .monospaced))
                .foregroundStyle(Palette.text)
                .frame(width: 110, alignment: .leading)
            Text(String(format: "%.2f s", seconds))
                .textRole(.secondary)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .frame(width: 52, alignment: .trailing)
            content
        }
        .frame(height: Metrics.formRow)
    }
}

extension Motion.Curve {
    /// The curve as the table's code writes it, the same in every language.
    var title: String {
        switch self {
        case .easeOut: "easeOut"
        case .easeInOut: "easeInOut"
        case let .cubic(startX, startY, endX, endY): "cubic(\(startX), \(startY), \(endX), \(endY))"
        case let .spring(bounce): "spring(bounce: \(bounce))"
        case .snappy: "snappy"
        case .smooth: "smooth"
        case let .damped(fraction): "damped(\(fraction))"
        }
    }
}
