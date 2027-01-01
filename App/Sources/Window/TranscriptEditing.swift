import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// Correcting a paragraph, and hearing it.
extension TranscriptDetail {
    private func startEditing(_ paragraph: TranscriptParagraph, in result: MeetingResult) {
        guard saveEdit() else {
            return
        }
        offer = nil
        player.pause()
        // Saving the correction before this one may have taken out a line over this paragraph. Its lines
        // then have other numbers than this click knows, so it is known again by when it starts.
        guard let now = library.recording(recording.id)?.result,
              let line = Transcript.line(paragraph.id, of: result.segments, in: now.segments) else {
            return
        }
        let paragraphs = Transcript.paragraphs(now)
        guard let row = Transcript.paragraph(of: line, in: paragraphs) else {
            return
        }
        draft = Transcript.text(of: paragraphs[row], in: now.segments, language: recording.language)
        editing = paragraphs[row]
    }

    /// Saves the correction that is open. False when it couldn't be written: its box stays then, with what was
    /// typed, and nothing may take its place.
    @discardableResult
    func saveEdit() -> Bool {
        guard let paragraph = editing else {
            return true
        }
        let old = recording.result.map { Transcript.text(of: paragraph, in: $0.segments, language: recording.language) } ?? ""
        let saved = deletions.change(recording.id, .text) {
            try queue.edit(recording.id, lines: paragraph.lines, text: draft, languageName: languageName)
        }
        guard saved else {
            return false
        }
        editing = nil
        if let result = library.recording(recording.id)?.result {
            offer = GlossaryOffer.make(recording: recording, paragraph: paragraph, edit: (old, draft), result: result,
                                       glossary: settings.glossary)
        }
        return true
    }

    private func play(line: Int, of result: MeetingResult) {
        saveEdit()
        // A sentence is a link before the audio is open (`canPlay`). Nothing plays then, so there is
        // nothing to follow, and no clicked line to remember.
        guard player.duration > 0 else {
            return
        }
        following.on = true
        let start = result.segments[line].start
        // Saving a correction may have taken out a line before this one, which then has another number:
        // that is the one playback says.
        let lines = library.recording(recording.id)?.result?.segments ?? result.segments
        following.clicked = Transcript.line(line, of: result.segments, in: lines) ?? line
        // The mic would record it: the sentence is found, and Play goes on from it afterwards.
        if recorder.isRecording {
            player.seek(to: start)
        } else {
            player.play(from: start)
        }
    }

    /// A paragraph, and under it the offer to remember a word that was corrected in it.
    func row(_ paragraph: TranscriptParagraph, of result: MeetingResult, alone: Bool) -> some View {
        let speaker = result.speakers.first { $0.index == paragraph.speaker }
        return VStack(alignment: .leading, spacing: 2) {
            ParagraphView(
                recording: recording,
                result: result,
                paragraph: paragraph,
                person: speaker?.personID.flatMap(library.person),
                name: speaker.map { label($0, in: result) } ?? tr("Speaker", "참여자"),
                number: speaker.map { TranscriptRenderer.number(of: $0, in: result, names: library.names) } ?? 0,
                cursor: cursor,
                player: player,
                canPlay: canPlay,
                canEdit: canEdit,
                draft: editing?.id == paragraph.id ? $draft : nil,
                marks: showsPlaces ? offer?.marks(in: paragraph.lines) ?? [:] : [:],
                found: found.mark,
                play: { play(line: $0, of: result) },
                edit: { startEditing(paragraph, in: result) },
                save: { saveEdit() },
                cancel: { editing = nil },
                reveal: alone ? { showAround(paragraph, of: result) } : nil
            )
            offerLine(under: paragraph)
        }
    }

    // MARK: Glossary

    /// The paragraph that has the offer under it, while one is shown.
    var offered: TranscriptParagraph.ID? {
        guard let offer, offer.recordingID == recording.id, editing == nil else {
            return nil
        }
        return offer.paragraphID
    }

    @ViewBuilder private func offerLine(under paragraph: TranscriptParagraph) -> some View {
        if let offer, offered == paragraph.id {
            GlossaryOfferLine(offer: offer, showsPlaces: $showsPlaces) {
                self.offer?.remember(in: settings)
            } replace: {
                showsPlaces = false
                deletions.change(recording.id, .replaceAll) { try self.offer?.replace(in: queue, languageName: languageName) }
            } undo: {
                // One more change for ⌘Z: what it has for Replace all would fit the text no more.
                if deletions.change(recording.id, .replaceAll, {
                    try offer.undo(settings: settings, queue: queue, languageName: languageName)
                }) {
                    self.offer = nil
                }
            } close: {
                self.offer = nil
            }
            // Under the text, past the avatar.
            .padding(.leading, 34)
            .transition(Motion.reveal)
        }
    }
}
