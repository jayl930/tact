import DesignSystem
import SwiftUI
import TactAudio
import TactCore

/// A note, or in its place the page for picking the segments its voices are learned from. The page slides in as
/// People's does, and the note back. Its text is where it was then: `TextPlace` keeps that, as for the summary.
struct NotePages: ViewModifier {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(VoiceListener.self) private var listener
    @Environment(Navigation.self) private var navigation
    @Environment(RecorderController.self) private var recorder
    let recording: Recording
    let player: TrackPlayer
    @Binding var choosesSegments: Bool
    /// The page was shown, so the note slides back. Just opened, it is simply there.
    @State private var returns = false

    func body(content: Content) -> some View {
        ZStack(alignment: .top) {
            if choosesSegments {
                NoteTeaching(recording: recording, teacher: teacher) { choosesSegments = false }
                    .modifier(PageArrival(from: .trailing, slides: true))
            } else {
                content.modifier(PageArrival(from: .leading, slides: returns))
            }
        }
        .clipped()
        .transaction(value: choosesSegments) { $0.animation = nil }
        .onChange(of: choosesSegments) {
            returns = true
            listener.stop()
        }
        // Transcribed again, or its audio is gone: there is nothing to pick from.
        .onChange(of: recording.teachesVoices) { _, now in
            if !now {
                choosesSegments = false
            }
        }
        // The list was searched and this note is still the one shown: it was found, and what was found is in it.
        .onChange(of: navigation.transcriptQuery) { _, query in
            if !query.isEmpty {
                choosesSegments = false
            }
        }
        .onRequest([.showNote]) { _ in choosesSegments = false }
        // One sound at a time: a voice from the panel or the page, or the note itself.
        .onChange(of: listener.playing == nil) { _, silent in
            if !silent {
                player.pause()
            }
        }
        .onChange(of: player.isPlaying) { _, now in
            if now {
                listener.stop()
            }
        }
        // The mic would record it. Asked here and not in the note, whose text would be drawn again for it.
        .onChange(of: recorder.isRecording) { _, now in
            if now {
                player.pause()
            }
        }
        .onLeave(listener.stop)
    }
}

/// The voices of one note, each with the segments it is learned from.
private struct NoteTeaching: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Deletions.self) private var deletions
    @Environment(VoiceListener.self) private var listener
    let recording: Recording
    let done: () -> Void
    @State private var session: TeachingSession

    init(recording: Recording, teacher: VoiceTeacher, done: @escaping () -> Void) {
        self.recording = recording
        self.done = done
        _session = State(initialValue: TeachingSession(teacher: teacher))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TeachHeader(session: session, back: tr("Back to the note", "기록으로 돌아가기"), done: done)
            if session.phase == .ready {
                // The first voice left to learn is open: its segments are what the page is for.
                TeachVoices(session: session, open: session.nextToLearn()) { voice, person in
                    deletions.change(recording.id, .speaker) {
                        // In the note first, which the page then follows.
                        try queue.relabel(recording.id, speaker: voice.id, as: person, languageName: Languages.name(recording.language))
                        session.setPerson(person, for: voice.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Not in `init`, which runs again whenever the note is drawn. The page is still clear then.
        .onAppear { session.start(recording) }
        .onEscapeUnderMenus(perform: done)
        // Space stops what is being heard. There is no one voice for it to start.
        .onRequest([.playPause]) { _ in listener.stop() }
    }
}
