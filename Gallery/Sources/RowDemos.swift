import DesignSystem
import SwiftUI

/// A list whose rows come and go, and a part of a page that opens in place: what is under them makes
/// room. With Reduce Motion nothing slides: the rows are in their places at once, and what opened only
/// fades in.
struct RowsDemo: View {
    @State private var meetings = [tr("Weekly sync", "주간 회의"), tr("Design review", "디자인 리뷰"), tr("Planning", "기획 회의")]
    @State private var made = 0
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Stage(title: tr("A row joins or leaves a list", "목록에 행이 들어오고 나가기"), part: "Motion.row · Motion.rowArrival") {
                VStack(alignment: .leading, spacing: Space.small) {
                    HStack(spacing: Space.small) {
                        PlayButton(label: tr("Add a row", "행 추가"), symbol: "plus") { add() }
                        PlayButton(label: tr("Remove a row", "행 빼기"), symbol: "minus") { remove() }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(meetings, id: \.self) { name in
                            line(name)
                                // As in the window's lists: a new row fades in, a deleted one is gone at once.
                                .transition(Motion.rowArrival)
                        }
                    }
                    .animation(Motion.row, value: meetings)
                }
            }
            Stage(title: tr("A question opens in place", "제자리에서 열리는 질문"), part: "Motion.expand · Motion.reveal") {
                VStack(alignment: .leading, spacing: Space.small) {
                    PlayButton(label: asking ? tr("Close", "닫기") : tr("Open", "열기"), symbol: asking ? "chevron.up" : "chevron.down") {
                        asking.toggle()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        line(tr("Weekly sync", "주간 회의"))
                        if asking {
                            Text(tr("Delete this meeting? Its transcripts stay.", "이 회의를 삭제할까요? 회의록은 그대로 남아요."))
                                .textRole(.secondary)
                                .foregroundStyle(Palette.warning)
                                .padding(.horizontal, 10)
                                .padding(.vertical, Space.small)
                                .transition(Motion.reveal)
                        }
                        line(tr("Design review", "디자인 리뷰"))
                        line(tr("Planning", "기획 회의"))
                    }
                    .animation(Motion.expand, value: asking)
                }
            }
        }
    }

    private func line(_ name: String) -> some View {
        Text(name)
            .textRole(.body)
            .foregroundStyle(Palette.text)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: 280, alignment: .leading)
            .frame(height: Metrics.row)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.row))
    }

    /// A new row goes in second: the first stays where it is and the ones under it make room.
    private func add() {
        made += 1
        let name = tr("New meeting \(made)", "새 회의 \(made)")
        meetings.insert(name, at: min(1, meetings.count))
    }

    private func remove() {
        if !meetings.isEmpty {
            meetings.remove(at: min(1, meetings.count - 1))
        }
    }
}

/// A button that grows into what it started, as Record does in the popover and Transcribe on Upload.
struct GrowingDemo: View {
    @State private var recording = false
    @State private var converting = false
    @State private var hoveringRecord = false
    @State private var hoveringConvert = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Stage(title: tr("In the popover's fold", "팝오버의 접힘으로"), part: "GrowingBox · reportsHover(to:) · Motion.fold") {
                GrowingBox(grown: recording, hovering: hoveringRecord, backing: Palette.background) {
                    start(hidden: recording, hovering: $hoveringRecord) {
                        withAnimation(Motion.fold) { recording = true }
                    }
                    // Always there and only shown once grown, like the recorder.
                    grown(tr("Recording", "녹음 중")) {
                        withAnimation(Motion.fold) { recording = false }
                    }
                    .opacity(recording ? 1 : 0)
                    .allowsHitTesting(recording)
                }
                .frame(width: 268)
            }
            Stage(title: tr("In a page's fade", "페이지의 서서히 바뀜으로"), part: "GrowingBox · Motion.fade · Motion.reveal") {
                GrowingBox(grown: converting, hovering: hoveringConvert) {
                    start(hidden: converting, hovering: $hoveringConvert) { converting = true }
                    // Put in when it has grown, like the progress on Upload.
                    if converting {
                        grown(tr("Transcribing", "변환 중")) { converting = false }
                            .transition(Motion.reveal)
                    }
                }
                .frame(width: 360)
                .animation(Motion.fade, value: converting)
            }
        }
    }

    private func start(hidden: Bool, hovering: Binding<Bool>, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableRow)
        .disabled(hidden)
        .accessibilityLabel(tr("Start", "시작"))
        // The box draws the outline that darkens under the pointer, around the button.
        .reportsHover(to: hovering)
        .opacity(hidden ? 0 : 1)
    }

    private func grown(_ title: String, stop: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .textRole(.body, emphasized: true)
                .foregroundStyle(Palette.text)
            Spacer()
            PlayButton(label: tr("Stop", "멈추기"), symbol: "stop.fill", action: stop)
        }
        .padding(.horizontal, 14)
    }
}
