import Foundation
import TactAudio
import TactCore
import TactEngineKit

/// Connects a recording's audio with its live text: the tracks' samples go from the tap straight to the
/// helper, and only the text comes by the main actor. Whether there is any is for `LiveRule` to say, and
/// that can change while it records.
@MainActor
final class LiveCapture {
    /// The recording that could be listened to, from the moment its devices start.
    private struct Running {
        var draft: LaunchDraft
        var session: RecordingSession
        var isPaused = false
        /// As it was when its captions began. They go on as that after a rest.
        var captioned: LaunchDraft?
        /// Listens to it while text is made.
        var tap: LiveTap?
    }

    let transcript: LiveTranscript
    private let engine: LiveEngineClient
    private let queue: ProcessingQueue
    /// Whether text is to be made now, of a recording of this meeting.
    private let makesText: (Meeting.ID?) -> Bool
    private var recording: Running?

    /// `typingExplainsCrash`: whether a dictation can be why the helper crashed just now.
    init(
        engine: LiveEngineClient, library: Library, queue: ProcessingQueue,
        makesText: @escaping (Meeting.ID?) -> Bool,
        typingExplainsCrash: @escaping @MainActor () -> Bool = { false }
    ) {
        self.engine = engine
        self.queue = queue
        self.makesText = makesText
        let transcript = LiveTranscript(engine: engine, person: { [library] in library.person($0) })
        self.transcript = transcript
        queue.liveExplainsCrash = { [weak transcript] in
            transcript?.explainsCrash == true || typingExplainsCrash()
        }
        // Both live as long as the app.
        NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak transcript] _ in
            MainActor.assumeIsolated { transcript?.setTooWarm(Self.isTooWarm) }
        }
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
    }

    private static var isTooWarm: Bool {
        [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
    }

    /// A recording is starting. Without live text it isn't even listened to.
    func begin(_ draft: LaunchDraft, _ session: RecordingSession) {
        end()
        recording = Running(draft: draft, session: session)
        follow()
    }

    /// The recording is something else now. Captions that have begun go on as they began, and ones that begin
    /// later have the people, the language and the mode of then. Which meeting's switch counts stays as it was
    /// at the start.
    func change(_ draft: LaunchDraft) {
        guard let before = recording?.draft else {
            return
        }
        recording?.draft = draft
        recording?.draft.meetingID = before.meetingID
    }

    func setPaused(_ paused: Bool) {
        recording?.isPaused = paused
        if paused {
            transcript.pause()
        } else {
            transcript.resume()
        }
    }

    /// The recording is over, or didn't start.
    func end() {
        stopListening()
        recording = nil
        transcript.end()
    }

    /// Begins or stops making text when what decides that has changed: the meeting's switch, Low Power
    /// Mode, or a model that got ready. Begun in the middle, it has what is said from there on. Stopped, it
    /// keeps what it has.
    func follow() {
        guard let recording else {
            return
        }
        let wanted = makesText(recording.draft.meetingID)
        if wanted, recording.tap == nil {
            startListening(to: recording)
        } else if !wanted, recording.tap != nil {
            stopListening()
            transcript.setResting(true)
        }
    }

    private func startListening(to recording: Running) {
        let draft = recording.captioned ?? recording.draft
        // Without a model that is ready: `follow` comes again once there is one.
        guard let job = queue.liveJob(language: draft.language, attendeeIDs: draft.attendeeIDs, mode: draft.mode) else {
            return
        }
        if transcript.hasBegun {
            transcript.goOn(with: job)
        } else {
            transcript.setTooWarm(Self.isTooWarm)
            transcript.begin(job, mode: draft.mode)
            if recording.isPaused {
                transcript.pause()
            }
            self.recording?.captioned = draft
        }
        let tap = LiveTap { [engine] batch, done in
            engine.send(LiveAudio(track: batch.source.track, start: batch.start, samples: batch.samples), done: done)
        } onPause: { [engine] source in
            engine.flush(source.track)
        }
        self.recording?.tap = tap
        recording.session.listen { tap.take($0, from: $1) }
    }

    private func stopListening() {
        guard let tap = recording?.tap else {
            return
        }
        recording?.session.listen(nil)
        tap.close()
        recording?.tap = nil
    }
}

extension RecordingSession.Source {
    fileprivate var track: TrackKind {
        switch self {
        case .microphone: .mic
        case .systemAudio: .system
        }
    }
}
