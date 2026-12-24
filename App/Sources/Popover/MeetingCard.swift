import DesignSystem
import SwiftUI
import TactCore

/// One question about a meeting, in two lines: record it, or stop now that it is over. The name opens
/// the list of saved meetings; the × shows under the pointer. One size, so nothing moves when another
/// meeting is picked.
struct MeetingCard: View {
    static let width: CGFloat = 250
    static let height: CGFloat = 48
    /// Room for the shadow beside and below the card, and above it for the ×.
    static let margin: CGFloat = 24
    static let topMargin: CGFloat = 10

    @Environment(MeetingAsker.self) private var asker
    @State private var hoveringAction = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 9) {
            Image("AppMark")
                .resizable()
                .frame(width: 20, height: 20)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(ended ? tr("Meeting ended", "회의가 끝났어요") : tr("Record this meeting?", "회의를 녹음할까요?"))
                    .textRole(.section)
                    .lineLimit(1)
                if ended {
                    EndedLine()
                } else {
                    MeetingCardPick()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .frame(width: Self.width, height: Self.height)
        .foregroundStyle(Palette.text)
        .background {
            shape
                .fill(Palette.background)
                .shadow(color: .black.opacity(0.14), radius: 1, y: 0.5)
                .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
        }
        .overlay { shape.strokeBorder(Palette.popoverEdge, lineWidth: 1) }
        .contentShape(shape)
        .contextMenu {
            if case .started(let app) = asker.shown {
                Button(tr("Don’t ask for \(MeetingAsker.name(of: app))", "\(MeetingAsker.name(of: app))에서는 묻지 않기")) {
                    asker.stopAsking(for: app)
                }
            }
        }
        .overlay(alignment: .topLeading) { close.offset(x: -7, y: -7) }
        .accessibilityElement(children: .contain)
        // It comes like the popover, only fading in where it is, but slower: nobody asked for it.
        .opacity(asker.cardIsIn ? 1 : 0)
        .padding(.top, Self.topMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .menuHost()
    }

    private var ended: Bool { asker.shown == .ended }

    private var action: some View {
        Button { ended ? asker.stop() : asker.record() } label: {
            Group {
                if ended {
                    Image(systemName: "stop.fill").font(.system(size: 9))
                } else {
                    MiniWave()
                }
            }
            .frame(width: 44, height: Metrics.control)
            .background(Palette.faint, in: Capsule())
            .overlay {
                Capsule().strokeBorder(hoveringAction ? Palette.outlineHover : Palette.outline, lineWidth: 1.5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .tracksHover($hoveringAction)
        .accessibilityLabel(ended ? tr("Stop and save", "정지하고 저장") : tr("Record", "녹음"))
    }

    private var close: some View {
        Button { asker.dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Palette.text)
                .frame(width: 18, height: 18)
                .background(Palette.control, in: Circle())
                .overlay { Circle().strokeBorder(Palette.popoverEdge, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.pressableIcon)
        .opacity(asker.pointerIsOn ? 1 : 0)
        .animation(Motion.hovering(asker.pointerIsOn), value: asker.pointerIsOn)
        .help(ended ? tr("Keep recording", "계속 녹음") : "")
        .accessibilityLabel(ended ? tr("Keep recording", "계속 녹음") : tr("Close", "닫기"))
    }
}

/// The meeting Record would start, and the list to pick another from.
private struct MeetingCardPick: View {
    @Environment(MeetingAsker.self) private var asker
    @Environment(Library.self) private var library
    @State private var hovering = false

    var body: some View {
        @Bindable var asker = asker
        let picked = library.meetings.first { $0.id == asker.meetingID }
        let name = picked?.name ?? tr("New meeting", "새 회의")
        let lit = hovering || asker.listShown
        Button { asker.listShown.toggle() } label: {
            HStack(spacing: Space.tight) {
                Text(name).textRole(.small).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
            }
            // Another meeting: the new name fades in and the old one is gone, so the two never overlap.
            .id(name)
            .transition(Motion.arrival)
            .foregroundStyle(lit ? Palette.text : Palette.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(asker.listShown ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: Space.tight))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tracksHover($hovering)
        .animation(Motion.swap, value: name)
        .animation(Motion.swap, value: asker.listShown)
        .padding(.leading, -5)
        .accessibilityLabel(tr("Meeting: \(name)", "회의: \(name)"))
        .tactMenu(isPresented: $asker.listShown, width: 180) { height in
            ScrollingMenu(height: height) {
                ForEach(library.meetings) { meeting in
                    MenuRow(meeting.name, trailing: meeting.id == picked?.id ? "checkmark" : nil) { asker.pick(meeting) }
                }
                if !library.meetings.isEmpty {
                    MenuDivider()
                }
                MenuRow(title: tr("New meeting", "새 회의"), trailing: picked == nil ? "checkmark" : nil) {
                    asker.pick(nil)
                } icon: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                }
            }
        }
    }
}

/// What is still being recorded, and for how long.
private struct EndedLine: View {
    @Environment(MeetingAsker.self) private var asker

    var body: some View {
        HStack(spacing: 0) {
            Text(asker.endedTitle).lineLimit(1)
            // It rests once answered, and while the card is away.
            TimelineView(.animation(minimumInterval: 0.5, paused: !asker.isAsking || !asker.cardIsIn)) { _ in
                Text(" · \(RecorderRow.format(asker.length))")
                    .monospacedDigit()
                    .contentTransition(.identity)
            }
            .fixedSize()
        }
        .textRole(.small)
        .foregroundStyle(Palette.secondary)
        .frame(height: 16)
    }
}
