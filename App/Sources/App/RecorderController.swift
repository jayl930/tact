import Foundation
import Observation
import os
import TactAudio
import TactCore

/// What the popover is about to record: a saved meeting, or a new one, with per-recording overrides.
struct LaunchDraft: Equatable {
    var meetingID: UUID?
    var title: String
    var mode: MeetingMode
    var language: String
    var folderID: UUID?
    var attendeeIDs: [UUID]
    /// How many people come besides them, as `Meeting.others`.
    var others: Int?

    /// As what the user says a recording is.
    var answer: MeetingAnswer {
        MeetingAnswer(meetingID: meetingID, title: title, mode: mode, language: language, folderID: folderID, attendeeIDs: attendeeIDs,
                      others: others)
    }
}

/// Drives the recording state machine and the capture session, and files the result in the library.
@MainActor
@Observable
final class RecorderController {
    private(set) var flow = RecordingFlow()
    /// What is being recorded. It can change until Stop; what is captured can't.
    private(set) var active: LaunchDraft?
    /// The meeting it was when Record was pressed, nil for a new one. Live captions and Presentation Mode go
    /// by this one to the end: the menu bar must not come back in the middle of a shared screen because
    /// another meeting's card goes by.
    private(set) var startedAs: Meeting.ID?
    /// The recording under way, or the last one, has what the Mac plays too. Settled when Record is pressed,
    /// or a moment later when Automatic finds that it doesn't start.
    private(set) var takesMacSound = false
    /// Why the last recording didn't start or ended early, for the popover. Saved in English.
    private(set) var lastError: String?
    /// The mic stopped, and starting it again didn't help so far.
    private(set) var micLost = false
    /// The mic gives nothing but digital silence.
    private(set) var micSilent = false
    /// What is wrong with system audio, until it is back.
    private(set) var systemAudioWarning: RecordingWarning?
    /// The disk of the recordings is nearly full.
    private(set) var isLowOnSpace = false
    /// Shown under the timer: the one that says most.
    var warning: RecordingWarning? {
        // One that is lost is silent too.
        micLost ? .micLost : micSilent ? .micSilent : systemAudioWarning ?? (isLowOnSpace ? .lowSpace : nil)
    }
    /// On the audio's clock, which stands still while the Mac sleeps, so the timer matches the recording.
    private var startedAt: Double?
    private var pausedTotal: Double = 0
    private var pausedSince: Double?

    /// Called when a recording begins (Record pressed) and when it is over.
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?
    /// The devices didn't start (a permission is missing, say): nothing was recorded.
    @ObservationIgnored var onStartFailed: (() -> Void)?
    /// What the recording is as the popover has it now, asked once more as it is put away.
    @ObservationIgnored var latestDraft: (() -> LaunchDraft?)?
    /// Stop was pressed, or the recording can't go on: nothing about it can be changed any more.
    @ObservationIgnored var onStopping: (() -> Void)?
    /// A recording was stopped, by the user or because it couldn't go on, and is put away.
    @ObservationIgnored var onStopped: (() -> Void)?
    /// Whether the user is asked which meeting a finished recording was, before it is transcribed.
    @ObservationIgnored var asksAbout: ((Recording) -> Bool)?
    /// It is put away, held, and there to be asked about.
    @ObservationIgnored var onAsk: ((Recording.ID) -> Void)?
    /// Something about the recording to tell on a card, and when it is no longer so.
    @ObservationIgnored var onNotice: ((MeetingPrompts.Notice) -> Void)?
    @ObservationIgnored var onNoticeOver: ((Set<MeetingPrompts.Notice>) -> Void)?
    /// The room went quiet, as after a meeting, or is loud again.
    @ObservationIgnored var onQuiet: ((Bool) -> Void)?

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let queue: ProcessingQueue
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let live: LiveCapture
    @ObservationIgnored private let recordingsDirectory: URL
    @ObservationIgnored private var session: RecordingSession?
    /// The devices being started. Stop cancels it and waits for it, so it is always over before the next Record.
    @ObservationIgnored private var starting: Task<Void, Never>?
    /// Puts the recording away that was stopped last. Quitting waits for it.
    @ObservationIgnored private var stopping: Task<Void, Never>?
    /// The card said that the mic is silent. Once per recording: someone may mute it all the time.
    @ObservationIgnored private var toldMicSilent = false
    /// Looks at the disk while it records.
    @ObservationIgnored private var spaceWatch: Task<Void, Never>?
    /// The recording being started or made. A new one on every Record, so anything still arriving from an
    /// earlier one is ignored.
    @ObservationIgnored private var recordingID: UUID?
    /// What its row in the library was last given; nil until it has one.
    @ObservationIgnored private var filed: LaunchDraft?
    /// Record was pressed in Automatic: only then may a silent system track go at Stop.
    @ObservationIgnored private var startedInAutomatic = false
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Recorder")

    init(library: Library, queue: ProcessingQueue, settings: AppSettings, live: LiveCapture, recordingsDirectory: URL) {
        self.library = library
        self.queue = queue
        self.settings = settings
        self.live = live
        self.recordingsDirectory = recordingsDirectory
    }

    var state: RecordingFlow.State { flow.state }
    var isRecording: Bool { flow.isActive }

    /// The recording saved by the last Stop, until its transcript has been opened or the next one starts.
    /// The popover shows how it's doing.
    var lastSaved: UUID? { settings.lastRecording.id }

    /// How loud it is right now, 0...1, for the level bars. Read on every frame they draw, so it is
    /// not observed: the bars' own timeline asks for it.
    var level: Float { isPaused ? 0 : session?.level ?? 0 }

    /// Also while a paused recording is being saved.
    var isPaused: Bool { pausedSince != nil }

    /// Seconds recorded so far, without pauses.
    var elapsed: Double {
        guard let startedAt else {
            return 0
        }
        return max(0, (pausedSince ?? HostClock.now) - startedAt - pausedTotal)
    }

    func clearError() {
        lastError = nil
    }

    /// The recording is in front of the user in the main window.
    func opened(_ recording: Recording) {
        var last = settings.lastRecording
        last.opened(recording)
        // Told on every change of what the window shows, which mostly changes nothing here.
        if last != settings.lastRecording {
            settings.lastRecording = last
        }
    }

    func start(_ draft: LaunchDraft) {
        guard state == .idle else {
            return
        }
        active = draft
        startedAs = draft.meetingID
        startedInAutomatic = draft.mode == .auto
        // Automatic does without when macOS doesn't allow it, which the popover says before, or when it doesn't
        // start, which is told once that is known.
        takesMacSound = draft.mode.needsSystemAudio || draft.mode.capturesSystemAudio && RecordingAccess.allowsSystemAudio
        lastError = nil
        systemAudioWarning = nil
        send(.startRequested)
    }

    /// Right after `start`: says under the timer that Automatic does without system audio because macOS doesn't
    /// allow it. False when that isn't so.
    func warnIfMicOnly() -> Bool {
        guard startedInAutomatic, !takesMacSound else {
            return false
        }
        systemAudioWarning = .micOnly
        return true
    }

    /// What the recording under way was renamed to in the window, since the popover last said what it is.
    var nameFromWindow: String? {
        guard let id = recordingID, let filed, let title = library.recording(id)?.title, title != filed.title else {
            return nil
        }
        return title
    }

    /// The recording under way is another meeting, or has other people or other settings. What is captured was
    /// settled at the start.
    func change(_ draft: LaunchDraft) {
        guard let active, state != .stopping, draft != active else {
            return
        }
        self.active = draft
        live.change(draft)
        // While its devices start it has no row yet: it gets one as what it is by then.
        guard let id = recordingID, let filed else {
            return
        }
        do {
            try library.update(id) { $0.refile(as: draft.answer, lastTitle: filed.title) }
            self.filed = draft
        } catch {
            // Tried again at the next change, and at Stop.
            logger.error("Could not change the recording: \(error.localizedDescription, privacy: .public)")
        }
    }

    func togglePause() {
        send(state == .paused ? .resumeRequested : .pauseRequested)
    }

    private func send(_ event: RecordingFlow.Event) {
        let wasActive = isRecording
        let effects = flow.send(event)
        if isRecording != wasActive {
            onActiveChange?(isRecording)
        }
        for effect in effects {
            perform(effect)
        }
        if event == .stopped {
            onStopped?()
        }
    }

    private func perform(_ effect: RecordingFlow.Effect) {
        switch effect {
        case .startCapture:
            let id = UUID()
            recordingID = id
            settings.lastRecording.nextStarted()
            starting = Task { await startCapture(id) }
        case .pauseCapture:
            session?.pause()
            live.setPaused(true)
            pausedSince = HostClock.now
        case .resumeCapture:
            session?.resume()
            live.setPaused(false)
            if let since = pausedSince {
                pausedTotal += HostClock.now - since
            }
            pausedSince = nil
            savePauses()
        case .stopCapture:
            onStopping?()
            // Here and not a turn later: a start that hasn't begun must not begin listening after the end.
            starting?.cancel()
            live.end()
            stopping = Task { await stopCapture() }
        case .notify(let message):
            lastError = message
            Notifier.post(title: "Tact", body: ErrorText.show(message))
        case .finishRecording:
            live.end()
            spaceWatch?.cancel()
            isLowOnSpace = false
            micLost = false
            micSilent = false
            toldMicSilent = false
            systemAudioWarning = nil
            active = nil
            startedAs = nil
            filed = nil
            startedAt = nil
            pausedTotal = 0
            pausedSince = nil
        }
    }

    private func directory(_ id: UUID) -> URL {
        recordingsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func startCapture(_ id: UUID) async {
        // Stop may have come before its turn: then nothing is started.
        guard let draft = active, !Task.isCancelled else {
            return
        }
        let session: RecordingSession
        do {
            session = try RecordingSession(options: .init(
                directory: directory(id),
                capturesSystemAudio: takesMacSound,
                systemAudioIsOptional: !draft.mode.needsSystemAudio,
                voiceProcessing: settings.usesVoiceCleanup(for: draft.mode),
                microphoneID: settings.microphoneID
            ))
            session.onEvent = { [weak self] event in
                Task { @MainActor in self?.handle(event, from: id) }
            }
            live.begin(draft, session)
            watchSpace()
            try await session.start()
        } catch {
            logger.error("Start failed: \(error.localizedDescription, privacy: .public)")
            discard(id, error)
            return
        }
        // Stop was pressed before the mic gave any sound: nothing worth keeping was recorded.
        if Task.isCancelled, !session.hasHeardSomething {
            _ = await session.stop()
            discard(id)
            return
        }
        startedAt = HostClock.now
        // Automatic goes on without it. Not after Stop: the mode would dim on a card that is on its way out.
        if state == .starting, takesMacSound, !session.recordsSystemAudio {
            takesMacSound = false
            warn(.systemAudioLost, .systemAudioLost)
        }
        if !takesMacSound {
            // Another mode may have been picked before that was known.
            active?.mode = draft.mode
        }
        do {
            // It may have been changed while the devices started.
            let latest = active ?? draft
            try save(latest, as: id, from: session)
            filed = latest
        } catch {
            logger.error("Could not save the new recording: \(error.localizedDescription, privacy: .public)")
            _ = await session.stop()
            discard(id, error)
            return
        }
        self.session = session
        // Says nothing after Stop, which goes on from here by itself.
        send(.started)
    }

    /// Keeps nothing of a start, and tells what went wrong unless Stop was pressed meanwhile.
    private func discard(_ id: UUID, _ error: (any Error)? = nil) {
        try? FileManager.default.removeItem(at: directory(id))
        recordingID = nil
        if let error, state == .starting {
            send(.startFailed(error.localizedDescription))
            onStartFailed?()
        }
    }

    /// Looks at the disk now and every minute. Less than 1 GB free is told, and the recording goes on; it is
    /// taken back once there is a little more than that again, so it doesn't come and go. The folder is there
    /// by now, also for the first recording.
    private func watchSpace() {
        spaceWatch = Task { [recordingsDirectory] in
            while !Task.isCancelled {
                let free = await Task.detached(priority: .utility) { recordingsDirectory.freeSpace }.value
                if let free, !Task.isCancelled {
                    if !isLowOnSpace, free < 1_000_000_000 {
                        isLowOnSpace = true
                        onNotice?(.lowSpace)
                    } else if isLowOnSpace, free > 1_200_000_000 {
                        isLowOnSpace = false
                        onNoticeOver?([.lowSpace])
                    }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// The recording's row, there from its first second so a crash doesn't lose it.
    private func save(_ draft: LaunchDraft, as id: UUID, from session: RecordingSession) throws {
        let directory = directory(id)
        try library.save(Recording(
            id: id,
            title: draft.title,
            // It and the folder may have been deleted while the devices started.
            meetingID: library.meetings.first { $0.id == draft.meetingID }?.id,
            // When the audio starts, before Record waited for the mic's first sound.
            startedAt: Date(timeIntervalSinceNow: session.startedAtHostSeconds - HostClock.now),
            mode: draft.mode,
            language: draft.language,
            folderID: library.folder(draft.folderID)?.id,
            attendeeIDs: draft.attendeeIDs,
            others: draft.others,
            audioDirectory: directory.path,
            micFileName: RecordingSession.micURL(in: directory).lastPathComponent,
            hasSystemTrack: session.recordsSystemAudio
        ))
    }

    private func stopCapture() async {
        // Cancelled, a start that is still on ends at once, with what the mic has given so far.
        await starting?.value
        let id = recordingID
        recordingID = nil
        guard let session, let id else {
            // Nothing was recorded, and the start has removed what there was.
            send(.stopped)
            return
        }
        self.session = nil
        let summary = await session.stop()
        let (status, reason) = QueuePolicy.statusAfterRecording(timing: settings.timing)
        var (keepsSystemTrack, expectsSystemAudio) = (true, true)
        var asks = false
        active = latestDraft?() ?? active
        let (latest, last) = (active, filed)
        // Someone who started in Online and picked Automatic later keeps both tracks, as after Stop.
        let allSound = startedInAutomatic ? summary.systemSound?.all : nil
        do {
            try library.update(id) {
                if let latest, let last, latest != last {
                    $0.refile(as: latest.answer, lastTitle: last.title)
                }
                $0.settleMode(long: summary.systemSound?.long, all: allSound)
                (keepsSystemTrack, expectsSystemAudio) = ($0.hasSystemTrack, $0.mode.capturesSystemAudio)
                $0.duration = summary.duration
                $0.endedAt = Date()
                $0.pauses = summary.pauses.map { RecordingPause(at: $0.at, length: $0.length) }
                $0.status = status
                $0.waitReason = reason
            }
            settings.lastRecording.saved(id)
            if let recording = library.recordings.first(where: { $0.id == id }), asksAbout?(recording) == true {
                asks = true
                queue.hold(id)
            }
            // Automatic turned out to be in person, and the Mac played next to nothing.
            if !keepsSystemTrack {
                try? FileManager.default.removeItem(at: RecordingSession.systemURL(in: directory(id)))
            }
        } catch {
            logger.error("Could not save recording: \(error.localizedDescription, privacy: .public)")
            Notifier.post(
                title: tr("Tact couldn't save the recording", "녹음을 저장하지 못했어요"),
                body: tr("Your audio is safe. Free up some space, then reopen Tact.",
                         "오디오는 안전하게 남아 있어요. 저장 공간을 확보한 뒤 Tact를 다시 실행해 주세요.")
            )
        }
        warnIfMissing(.microphone, seconds: summary.micSeconds, of: summary.duration)
        if expectsSystemAudio, let seconds = summary.systemSeconds {
            warnIfMissing(.systemAudio, seconds: seconds, of: summary.duration)
        }
        send(.stopped)
        queue.kick()
        if asks {
            onAsk?(id)
        }
    }

    /// Devices take a moment to start, so a short recording always misses a little.
    private func warnIfMissing(_ source: RecordingSession.Source, seconds: Double, of duration: Double) {
        guard duration - seconds > max(5, duration * 0.1) else {
            return
        }
        let language = AppLanguage.current
        let (recorded, whole) = (language.length(seconds), language.length(duration))
        Notifier.post(
            title: tr("Part of the recording is missing", "녹음 일부가 빠졌어요"),
            body: source == .microphone
                ? tr("\(recorded) of \(whole) have microphone audio.", "전체 \(whole) 중 \(recorded)만 마이크 소리가 녹음됐어요.")
                : tr("\(recorded) of \(whole) have system audio.", "전체 \(whole) 중 \(recorded)만 시스템 오디오가 녹음됐어요.")
        )
    }

    /// System audio that is lost is silent too: that would say less.
    private func warn(_ warning: RecordingWarning, _ notice: MeetingPrompts.Notice) {
        guard systemAudioWarning != .systemAudioLost else {
            return
        }
        systemAudioWarning = warning
        onNotice?(notice)
    }

    /// Never after `micOnly`, which has no system audio to come back.
    private func systemAudioIsBack() {
        systemAudioWarning = nil
        onNoticeOver?([.systemAudioLost, .systemAudioSilent])
    }

    private func micIsOff(_ isOff: Bool) {
        micSilent = isOff
        guard isOff else {
            onNoticeOver?([.micSilent])
            return
        }
        if !toldMicSilent {
            toldMicSilent = true
            onNotice?(.micSilent)
        }
        RecordingNotification.micOff.post()
    }

    private func handle(_ event: RecordingSession.Event, from id: UUID) {
        guard id == recordingID else {
            return
        }
        switch event {
        case .sourceLost(_, nothingLeft: true):
            send(.captureLost("Recording stopped because no audio was detected. Everything up to that point was saved."))
        case .sourceLost(.microphone, _):
            if !micLost {
                micLost = true
                onNotice?(.micLost)
            }
            RecordingNotification.micLost.post()
        case .sourceLost(.systemAudio, _):
            warn(.systemAudioLost, .systemAudioLost)
            RecordingNotification.systemAudioLost.post()
        case .writeFailed(let reason):
            send(.captureLost("Recording stopped: the audio couldn't be saved. \(reason)"))
        case .usingDefaultMicrophone:
            RecordingNotification.defaultMicrophone.post()
        case .sourceSilent(.microphone):
            // Already told, when it gives no sound at all.
            if !micSilent {
                RecordingNotification.micSilent.post()
            }
        case .micOff(let isOff):
            micIsOff(isOff)
        case .sourceSilent(.systemAudio) where active?.mode.needsSystemAudio != true:
            // As it should be in person, which Automatic may turn out to be.
            break
        case .sourceSilent(.systemAudio):
            // Already told when it was lost.
            if systemAudioWarning != .systemAudioLost {
                warn(.systemAudioSilent, .systemAudioSilent)
                RecordingNotification.systemAudioSilent.post()
            }
        case .sourceBack(.microphone):
            micLost = false
            onNoticeOver?([.micLost])
        case .sourceBack(.systemAudio):
            systemAudioIsBack()
        case .slept:
            savePauses()
            onNotice?(.slept)
        case .quiet(let isQuiet):
            onQuiet?(isQuiet)
        }
    }
}

// MARK: Stopping and saving

extension RecorderController {
    func stop() {
        send(.stopRequested)
    }

    /// Stops, and waits until the recording is saved. At once when none is on.
    func stopAndSave() async {
        stop()
        await stopping?.value
    }

    /// Saves the pauses so far, as they come and not only at Stop: after a crash nothing else tells where they were.
    private func savePauses() {
        guard let id = recordingID, let session else {
            return
        }
        do {
            try library.update(id) { $0.pauses = session.pauses.map { RecordingPause(at: $0.at, length: $0.length) } }
        } catch {
            // Saved with the next one, and at Stop.
            logger.error("Could not save the pauses: \(error.localizedDescription, privacy: .public)")
        }
    }
}
