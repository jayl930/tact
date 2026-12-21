import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// After a word was corrected in a transcript: one line under the paragraph that offers to remember the
/// spelling and to fix the same word elsewhere in this transcript. Ignored, it goes away with the next
/// edit; nothing happens unless a button is pressed.
struct GlossaryOffer: Equatable {
    let recordingID: Recording.ID
    /// The paragraph the line sits under.
    let paragraphID: TranscriptParagraph.ID
    let correction: WordCorrection
    /// Where Replace all writes the word, found when the line appeared.
    let places: [WordPlace]
    /// Already in the glossary with this spelling, or remembered from this line.
    var remembered: Bool
    /// The glossary before Remember, for Undo. Nil when Remember wasn't pressed.
    var glossaryBefore: Glossary?
    /// The transcript before Replace all, for Undo. Nil when it wasn't pressed.
    var transcriptBefore: MeetingResult?

    /// Nil when the edit was not a spelling, or there is nothing to offer.
    static func make(recording: Recording, paragraph: TranscriptParagraph, edit: (old: String, new: String),
                     result: MeetingResult, glossary: Glossary) -> GlossaryOffer? {
        guard let correction = Transcript.correction(from: edit.old, to: edit.new, language: recording.language) else {
            return nil
        }
        let places = Transcript.places(of: correction, in: result, language: recording.language)
        let known = glossary.entries.contains { $0.word == correction.word && $0.heard.contains(correction.heard) }
        guard !known || !places.isEmpty else {
            return nil
        }
        return GlossaryOffer(recordingID: recording.id, paragraphID: paragraph.id, correction: correction, places: places,
                             remembered: known)
    }

    /// Remembers the spelling; Undo puts the glossary back as it was.
    @MainActor mutating func remember(in settings: AppSettings) {
        glossaryBefore = settings.glossary
        settings.glossary.add(correction.word, heard: [correction.heard])
        remembered = true
    }

    /// Writes the word at every place in the transcript. Returns false if the file was edited by hand.
    @MainActor mutating func replace(in queue: ProcessingQueue, languageName: String) -> Bool? {
        guard let result = queue.library.recording(recordingID)?.result else {
            return nil
        }
        transcriptBefore = result
        return try? queue.replace(recordingID, places: places, with: correction, languageName: languageName)
    }

    /// Takes back what this line did.
    @MainActor func undo(settings: AppSettings, queue: ProcessingQueue, languageName: String) -> Bool? {
        if let glossaryBefore {
            settings.glossary = glossaryBefore
        }
        guard let transcriptBefore else {
            return nil
        }
        return try? queue.undoReplace(recordingID, places: places, with: correction, before: transcriptBefore,
                                      languageName: languageName)
    }

    var replaced: Bool { transcriptBefore != nil }
    var canUndo: Bool { glossaryBefore != nil || transcriptBefore != nil }
    /// Everything offered was done: the line only keeps Undo for a moment.
    var isDone: Bool { remembered && (places.isEmpty || replaced) }

    /// The words Replace all would change in one line, to mark them while the pointer is on it.
    func marks(in lines: [Int]) -> [Int: Set<Int>] {
        var marks: [Int: Set<Int>] = [:]
        for place in places where lines.contains(place.line) {
            marks[place.line, default: []].insert(place.word)
        }
        return marks
    }
}

struct GlossaryOfferLine: View {
    let offer: GlossaryOffer
    /// True while the pointer is on Replace all.
    @Binding var showsPlaces: Bool
    let remember: () -> Void
    let replace: () -> Void
    let undo: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if offer.remembered {
                done(tr("Saved \"\(offer.correction.word)\"", "'\(offer.correction.word)' 기억함"))
            } else {
                button(tr("Save \"\(offer.correction.word)\"", "'\(offer.correction.word)' 기억하기"), action: remember)
            }
            if !offer.places.isEmpty {
                dot
                if offer.replaced {
                    done(tr("Replaced \(offer.places.count)", "\(offer.places.count)곳 바꿈"))
                } else {
                    button(tr("Replace all (\(offer.places.count))", "모두 바꾸기 (\(offer.places.count))"), action: replace)
                        .onHover { showsPlaces = $0 }
                }
            }
            if offer.canUndo {
                dot
                button(tr("Undo", "되돌리기"), quiet: true, action: undo)
            }
        }
        .frame(height: Metrics.control)
        .transaction { $0.animation = nil }
        // Once everything is done, the line stays only long enough to undo.
        .task(id: offer.isDone) {
            guard offer.isDone else {
                return
            }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled {
                close()
            }
        }
        .onDisappear { showsPlaces = false }
    }

    private var dot: some View {
        Text(verbatim: "·").textRole(.small).foregroundStyle(Palette.secondary)
    }

    private func done(_ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
            Text(title).textRole(.small)
        }
        .foregroundStyle(Palette.secondary)
        .padding(.horizontal, 4)
    }

    private func button(_ title: String, quiet: Bool = false, action: @escaping () -> Void) -> some View {
        OfferButton(title: title, quiet: quiet, action: action)
    }
}

/// Text that gets a background on hover, as the quiet buttons do.
private struct OfferButton: View {
    let title: String
    let quiet: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .textRole(.small, emphasized: !quiet)
                .foregroundStyle(quiet ? Palette.secondary : Palette.text)
                .padding(.horizontal, 6)
                .frame(height: Metrics.smallControl)
                .background(hovering ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: Radius.small))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
    }
}
