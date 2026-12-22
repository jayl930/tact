import DesignSystem
import SwiftUI
import TactCore

/// What a transcript's file is called, as one row like the settings above it: the name it makes, then a
/// pop-up of common forms with what each reads. "Make your own…" opens the pieces under the row; a form
/// that is none of the common ones keeps them open.
struct FileNameRow: View {
    @Binding var template: FileNameTemplate
    /// A made-up recording of the meeting, to show what each piece reads.
    let example: Recording
    let languageName: String
    /// Grey text under the row's name.
    var note: String?
    /// Only summaries are saved as files: the name shown is a summary's.
    var ofSummary = false
    @State private var making = false

    /// The forms most people pick, the plain one first.
    static let forms: [FileNameTemplate] = [
        .standard,
        FileNameTemplate([.date, .range, .meeting]),
        FileNameTemplate([.date, .weekday, .meeting]),
        FileNameTemplate([.meeting, .date])
    ]

    private var custom: Bool { making || !Self.forms.contains(template) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The name it makes sits beside the pop-up; where it doesn't fit whole, it goes under the
            // row's name, on up to two lines, rather than lose its middle.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.medium) {
                    label(showing: false)
                    Spacer(minLength: Space.medium)
                    made(lines: 1).fixedSize()
                    picker
                }
                RowFit {
                    label(showing: true)
                    picker
                }
            }
            .padding(.vertical, Space.small)
            .frame(minHeight: Metrics.formRow)
            if custom {
                FileNamePieces(template: $template, example: example, languageName: languageName)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
        }
    }

    private func label(showing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr("File name", "파일 이름")).textRole(.body)
            if let note {
                Text(note).textRole(.small).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if showing {
                made(lines: 4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func made(lines: Int) -> some View {
        Text(fileName(template))
            .textRole(.small)
            .monospacedDigit()
            .foregroundStyle(Palette.secondary)
            .lineLimit(lines)
    }

    private var picker: some View {
        PopUpValue(label: tr("File name", "파일 이름"), value: custom ? tr("Your own", "직접 만들기") : title(template), width: 420) {
            ForEach(Self.forms, id: \.stored) { form in
                MenuRow(title(form), detail: fileName(form), trailing: !custom && form == template ? "checkmark" : nil) {
                    withAnimation(Motion.row) {
                        making = false
                        template = form
                    }
                }
            }
            MenuDivider()
            MenuRow(tr("Make your own…", "직접 만들기…"), trailing: custom ? "checkmark" : nil) {
                withAnimation(Motion.row) { making = true }
            }
        }
    }

    private func title(_ form: FileNameTemplate) -> String {
        form.pieces.map { $0.title(.current) }.joined(separator: " · ")
    }

    private func fileName(_ form: FileNameTemplate) -> String {
        let name = form.fileName(for: example, languageName: languageName, language: .current)
        return ofSummary ? SummaryRenderer.fileName(forTranscript: name, language: .current) : name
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

/// The pieces of a file name in one field: × takes one out, typed words become a piece on Return, and
/// "+ Piece" at the end lists the rest with what each reads.
private struct FileNamePieces: View {
    @Binding var template: FileNameTemplate
    let example: Recording
    let languageName: String
    @State private var typing = ""
    @State private var adding = false
    @FocusState private var typingPiece: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            FlowLayout(spacing: 6) {
                ForEach(Array(template.pieces.enumerated()), id: \.offset) { index, piece in
                    PickedPiece(title: piece.title(.current), typed: isTyped(piece)) {
                        withAnimation(Motion.chip) { _ = template.pieces.remove(at: index) }
                    }
                }
                TextField(hint: tr("Type", "직접 입력"), text: $typing)
                    .textFieldStyle(.plain)
                    .textRole(.secondary)
                    .frame(width: 96, height: Metrics.smallControl)
                    .focused($typingPiece)
                    .onSubmit(addTyped)
                    .accessibilityLabel(tr("Words to add to the file name", "파일 이름에 넣을 글자"))
            }
            Text(verbatim: ".md").textRole(.secondary).foregroundStyle(Palette.secondary)
            Button { adding.toggle() } label: {
                Label(tr("Piece", "조각"), systemImage: "plus")
                    .textRole(.small)
                    .labelStyle(TightLabel())
                    .padding(.horizontal, 8)
                    .frame(height: Metrics.smallControl)
                    .background(adding ? Palette.control : Color.clear, in: RoundedRectangle(cornerRadius: Radius.small))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .tactMenu(isPresented: $adding, width: 260, trailing: true) { _ in
                ForEach(FileNameTemplate.Piece.offered, id: \.self) { piece in
                    let picked = template.pieces.contains(piece)
                    MenuRow(piece.title(.current), detail: value(piece), trailing: picked ? "checkmark" : nil, stays: true) {
                        withAnimation(Motion.chip) {
                            if picked {
                                template.pieces.removeAll { $0 == piece }
                            } else {
                                template.pieces.append(piece)
                            }
                        }
                    }
                }
            }
            .accessibilityLabel(tr("Add a piece", "조각 넣기"))
        }
        .padding(6)
        .frame(minHeight: 36)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
        .focusRing(typingPiece)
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
}

/// An icon and its title closer together than a plain label.
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9, weight: .bold))
            configuration.title
        }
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
        .animation(Motion.hovering(hovering), value: hovering)
    }
}
