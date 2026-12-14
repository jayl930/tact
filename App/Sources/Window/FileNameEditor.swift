import DesignSystem
import SwiftUI
import TactCore

/// What a transcript's file is called: the pieces picked, in a field, and the ones that can be added,
/// each with what it would read. Typed words become a piece of their own on Return.
struct FileNameEditor: View {
    @Binding var template: FileNameTemplate
    /// A made-up recording of the meeting, to show what each piece reads.
    let example: Recording
    let languageName: String
    @State private var typing = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            field
            Text(tr("Preview · ", "미리보기 · ") + preview)
                .textRole(.small)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(tr("Add a piece", "넣을 수 있는 조각"))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .padding(.top, Space.small)
            FlowLayout(spacing: 8) {
                ForEach(FileNameTemplate.Piece.offered, id: \.self) { piece in
                    offer(piece)
                }
            }
        }
    }

    private var field: some View {
        HStack(alignment: .center, spacing: 6) {
            FlowLayout(spacing: 6) {
                ForEach(Array(template.pieces.enumerated()), id: \.offset) { index, piece in
                    PickedPiece(title: piece.title(.current), typed: isTyped(piece)) {
                        withAnimation(Motion.chip) { _ = template.pieces.remove(at: index) }
                    }
                }
                TextField(hint: template.pieces.isEmpty ? tr("Pick pieces below", "아래에서 조각을 골라 주세요") : tr("Type", "직접 입력"),
                          text: $typing)
                    .textFieldStyle(.plain)
                    .textRole(.secondary)
                    .frame(width: 96, height: Metrics.smallControl)
                    .onSubmit(addTyped)
                    .accessibilityLabel(tr("Words to add to the file name", "파일 이름에 넣을 글자"))
            }
            Text(verbatim: ".md").textRole(.secondary).foregroundStyle(Palette.secondary)
        }
        .padding(6)
        .frame(minHeight: 36)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
    }

    private func offer(_ piece: FileNameTemplate.Piece) -> some View {
        Button {
            withAnimation(Motion.chip) { template.pieces.append(piece) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(piece.title(.current))
                    .textRole(.small)
                    .padding(.horizontal, 10)
                    .frame(height: Metrics.smallControl)
                    .overlay(RoundedRectangle(cornerRadius: Radius.small).strokeBorder(Palette.outline, lineWidth: 1))
                Text(value(piece))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(Palette.dim)
                    .lineLimit(1)
                    .padding(.leading, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(tr("Add \(piece.title(.current))", "\(piece.title(.current)) 넣기"))
        .accessibilityValue(value(piece))
    }

    private func isTyped(_ piece: FileNameTemplate.Piece) -> Bool {
        if case .text = piece {
            return true
        }
        return false
    }

    private func value(_ piece: FileNameTemplate.Piece) -> String {
        FileNameTemplate.value(of: piece, for: example, languageName: languageName, language: .current)
    }

    private var preview: String {
        template.fileName(for: example, languageName: languageName, language: .current)
    }

    /// Typed words, without what a file name can't hold.
    private func addTyped() {
        let words = typing.components(separatedBy: CharacterSet(charactersIn: "/:{}")).joined()
            .trimmingCharacters(in: .whitespaces)
        typing = ""
        guard !words.isEmpty else {
            return
        }
        withAnimation(Motion.chip) {
            template.pieces += words.split(separator: " ").map { .text(String($0)) }
        }
    }

    /// A recording of the meeting from 11:05 to 11:40 today, for the preview.
    static func example(title: String, mode: MeetingMode, language: String, attendees: [UUID]) -> Recording {
        let start = Calendar.current.date(bySettingHour: 11, minute: 5, second: 0, of: Date()) ?? Date()
        var recording = Recording(title: title, meetingID: nil, startedAt: start, mode: mode, language: language,
                                  folderID: nil, attendeeIDs: attendees, audioDirectory: "", hasSystemTrack: false)
        recording.duration = 35 * 60
        recording.endedAt = start.addingTimeInterval(35 * 60)
        recording.status = .done
        return recording
    }
}

/// A piece in the file name: × under the pointer takes it out.
private struct PickedPiece: View {
    let title: String
    /// Words the user typed, shown plainer than a piece Tact fills in.
    let typed: Bool
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 3) {
            Text(title).textRole(.small).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .opacity(hovering ? 1 : 0)
            .accessibilityLabel(tr("Remove \(title)", "\(title) 빼기"))
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: Metrics.smallControl)
        .background(typed ? Color.clear : Palette.control, in: RoundedRectangle(cornerRadius: Radius.small))
        .overlay {
            if typed {
                RoundedRectangle(cornerRadius: Radius.small).strokeBorder(Palette.outline, lineWidth: 1)
            }
        }
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}
