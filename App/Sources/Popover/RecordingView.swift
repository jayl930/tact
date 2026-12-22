import DesignSystem
import SwiftUI
import TactCore

/// Inside the grown Record box: level bars and the timer on the left, round pause/stop on the right.
/// Paused: the bars stop, the timer dims and slowly blinks, pause becomes play. Nothing red.
struct RecorderRow: View {
    @Environment(RecorderController.self) private var recorder
    @Environment(PopoverModel.self) private var popover
    /// The time when recording stopped, shown while the recorder folds away instead of 00:00.
    @State private var stoppedAt: TimeInterval = 0

    var body: some View {
        let paused = recorder.isPaused
        let stopped = recorder.state == .stopping || !recorder.isRecording
        let busy = recorder.state == .starting || recorder.state == .stopping
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                // Only what moves is in the timeline, and it rests while the popover is closed: the panel is
                // kept, and drew its bars 30 times a second through the whole meeting.
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: stopped || !popover.isOpen)) { context in
                    HStack(spacing: 12) {
                        LevelBars(date: context.date, running: !paused && !stopped, level: Double(recorder.level))
                        Text(Self.format(stopped ? stoppedAt : recorder.elapsed))
                            .font(.system(size: 26, weight: .light))
                            .kerning(-0.5)
                            .monospacedDigit()
                            .foregroundStyle(paused ? Palette.dim : Palette.text)
                            .opacity(paused ? Self.blink(context.date) : 1)
                            // Opening goes from the time it was closed at to now at once.
                            .contentTransition(.identity)
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    RoundControl(
                        systemImage: paused ? "play.fill" : "pause.fill",
                        size: 10,
                        label: paused ? tr("Resume", "계속") : tr("Pause", "일시정지"),
                        fill: paused ? Palette.off : Palette.control
                    ) {
                        recorder.togglePause()
                    }
                    .disabled(busy)
                    RoundControl(systemImage: "stop.fill", size: 9, label: tr("Stop and save", "정지하고 저장"), fill: Palette.control) {
                        recorder.stop()
                    }
                    .disabled(recorder.state == .stopping)
                }
            }
        }
        .animation(Motion.pause, value: paused)
        .onChange(of: recorder.state) { old, new in
            if new == .stopping || (old != .idle && new == .idle && stoppedAt == 0) {
                stoppedAt = recorder.elapsed
            } else if new == .starting {
                stoppedAt = 0
            }
        }
    }

    /// 1 → 0.35 → 1 every 1.6 s.
    private static func blink(_ date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
        return 0.675 + 0.325 * cos(phase * 2 * .pi)
    }

    static func format(_ duration: TimeInterval) -> String {
        let total = Int(duration)
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}

/// Five bars that rise and fall with what the mic hears; low and still when it hears nothing, so a
/// muted mic shows at a glance, and flat when paused.
struct LevelBars: View {
    let date: Date
    let running: Bool
    /// How loud it is now, 0...1.
    var level: Double = 1
    private let delays: [Double] = [0, 0.15, 0.3, 0.1, 0.25]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(delays.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Palette.text)
                    .frame(width: 3, height: 18)
                    .scaleEffect(x: 1, y: scale(delays[i]), anchor: .center)
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    private func scale(_ delay: Double) -> CGFloat {
        guard running else {
            return 0.3
        }
        let phase = (date.timeIntervalSinceReferenceDate - delay).truncatingRemainder(dividingBy: 0.9) / 0.9
        // Each bar moves a little on its own, as far as the sound allows.
        let wave = 0.55 + 0.45 * (0.5 - 0.5 * cos(phase * 2 * .pi))
        return 0.3 + 0.7 * min(1, max(0, level)) * wave
    }
}

/// The small five-bar wave glyph on the Record button.
struct MiniWave: View {
    var scale: CGFloat = 1
    private let heights: [CGFloat] = [5, 10, 7, 12, 6]

    var body: some View {
        HStack(spacing: 2 * scale) {
            ForEach(heights.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: scale)
                    .frame(width: 2 * scale, height: heights[i] * scale)
            }
        }
        .frame(height: 12 * scale)
        .accessibilityHidden(true)
    }
}

struct RoundControl: View {
    let systemImage: String
    let size: CGFloat
    let label: String
    let fill: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size))
                .symbolSwap(systemImage)
                .foregroundStyle(Palette.text)
                .frame(width: 32, height: 32)
                .background(fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
