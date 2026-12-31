import AppKit
import AVFoundation
import os
import Synchronization
import TactAudio
import TactCore
import TactEngineKit

/// Types what is said into whatever app is in front, for as long as the key is held. `TypingFlow` says what
/// the key means; this has it done: the microphone, the helper that makes the text, and the clipboard that
/// puts it in. Nothing that is heard is saved or written to the log.
///
/// Every dictation is an object of its own, and whatever arrives late says which one it is of: one that is
/// over changes nothing any more.
@MainActor
final class VoiceTypingController {
    enum Readiness {
        case ready(LiveJob)
        case missing(TypingPill.Note)
    }

    let pill = TypingPill()
    let access: AccessibilityAccess
    /// Where a model is downloaded, and where macOS lets Tact use the microphone.
    var openModelSettings: () -> Void = {}
    var openMicrophoneSettings: () -> Void = {}

    private let settings: AppSettings
    private let engine: any TypingEngine
    /// What a dictation in a language is heard with.
    private let readiness: (String) -> Readiness
    private let watcher = KeyWatcher()
    private let paster = TextPaster()
    private let microphone = TypingMicrophone()
    /// Starts and stops the microphone, in the order it was asked for: the device takes up to a third of a
    /// second, and neither the key nor the pill may wait for it.
    private let devices = DispatchQueue(label: "Kryptic.Tact.typing", qos: .userInteractive)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Typing")

    private var flow = TypingFlow()
    private var current: Dictation?
    /// What couldn't be made into text, for as long as its note shows.
    private var failed: Dictation?
    /// Makes the text of `current` and puts it in.
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    /// When `timer` looks at the flow again.
    private var timerRings: Double?
    private var noteTimer: Task<Void, Never>?
    /// Where text last went in, and when.
    private var lastTyped: (app: pid_t, at: Double)?

    /// The end of a word comes after the key is let go, and sound reaches Tact about a tenth of a second late.
    private static let tail = 0.15
    /// Loud enough to be a voice, as a level of the bars.
    private static let voice: Float = 0.2
    /// Nothing heard for this long says something about the microphone. Shorter, it was only a try.
    private static let silence = 1.0

    init(
        settings: AppSettings, access: AccessibilityAccess, engine: any TypingEngine, readiness: @escaping (String) -> Readiness
    ) {
        self.settings = settings
        self.access = access
        self.engine = engine
        self.readiness = readiness
        settings.onTypingChange = { [weak self] in self?.follow() }
        access.onChange = { [weak self] in self?.follow() }
        watcher.onKeyDown = { [weak self] in self?.send(.keyDown) }
        watcher.onKeyUp = { [weak self] in self?.send(.keyUp) }
        watcher.onOtherKey = { [weak self] in self?.send(.otherKey) }
        watcher.onEscape = { [weak self] in self?.send(.escape) }
        watcher.onLost = { [weak self] in self?.access.refresh() }
        pill.onCancel = { [weak self] in self?.cancelled() }
        pill.onFinish = { [weak self] in self?.send(.finishRequested) }
        pill.onAct = { [weak self] in self?.act(on: $0) }
        cancelWhenAway()
    }

    /// Watches the key, or stops that, as the settings and macOS allow it. Call it whenever they change.
    func follow() {
        let key = settings.typesByVoice && access.isAllowed ? settings.typingKey : nil
        guard key != watcher.key else {
            return
        }
        send(.cancelRequested)
        if let key {
            watcher.start(key)
        } else {
            watcher.stop()
        }
    }

    /// Nobody is there to talk, and the key's release may never be told.
    private func cancelWhenAway() {
        let leave: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.send(.cancelRequested)
                self?.watcher.forgetKey()
            }
        }
        // It lives as long as the app.
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: leave)
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: leave
        )
    }

    // MARK: The flow

    private func send(_ event: TypingFlow.Event) {
        for effect in flow.handle(event, at: HostClock.now) {
            perform(effect)
        }
        watcher.watchesKeys = !flow.isIdle
        setTimer()
    }

    private func perform(_ effect: TypingFlow.Effect) {
        switch effect {
        case .begin: begin()
        case .showListening: show(.listening)
        case .showLocked: show(.locked)
        case .finish: finish()
        case .retry: retry()
        case .cancel: cancel()
        }
    }

    /// Wakes the flow at its deadline. One that moved further away, as with every word that is heard, is only
    /// looked at again when the old one comes.
    private func setTimer() {
        guard let deadline = flow.deadline else {
            timer?.cancel()
            timerRings = nil
            return
        }
        if let timerRings, timerRings <= deadline {
            return
        }
        timer?.cancel()
        timerRings = deadline
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline - HostClock.now)))
            guard let self, !Task.isCancelled else {
                return
            }
            timerRings = nil
            send(.tick)
        }
    }

    // MARK: Listening

    /// The microphone first: the first word may be on its way.
    private func begin() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            current = Dictation(nil, engine: engine, problem: .needsMicrophone)
            return
        }
        switch readiness(settings.typingLanguage) {
        case .missing(let note):
            current = Dictation(nil, engine: engine, problem: note)
        case .ready(let job):
            let dictation = Dictation(job, engine: engine)
            current = dictation
            pill.levels.reset()
            startMicrophone(for: dictation)
            engine.start(job)
            dictation.speech.sendToEngine()
        }
    }

    private func startMicrophone(for dictation: Dictation) {
        let speech = dictation.speech
        let onLevels: @Sendable ([Float]) -> Void = { [weak self] levels in
            // Not a Task: these have to arrive in the order they were heard.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.heard(levels, in: dictation) }
            }
        }
        let onFailure: @Sendable (String) -> Void = { [weak self] message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.microphoneFailed(message, in: dictation) }
            }
        }
        devices.async { [microphone, microphoneID = settings.microphoneID] in
            // Let go, or a shortcut, before it was its turn.
            guard !speech.isClosed else {
                return
            }
            do {
                try microphone.start(microphoneID: microphoneID, onAudio: { samples, _ in speech.add(samples) }, onLevels: onLevels)
            } catch {
                onFailure(error.localizedDescription)
            }
        }
    }

    private func heard(_ levels: [Float], in dictation: Dictation) {
        guard dictation === current else {
            return
        }
        pill.levels.add(levels)
        let loudest = levels.max() ?? 0
        dictation.loudest = max(dictation.loudest, loudest)
        if loudest >= Self.voice {
            send(.speech)
        }
    }

    /// The note comes as soon as the pill does, or now if that is there already.
    private func microphoneFailed(_ message: String, in dictation: Dictation) {
        logger.error("The microphone didn't start: \(message, privacy: .public)")
        guard dictation === current else {
            return
        }
        dictation.problem = .silent
        engine.cancel()
        if pill.stage == .listening || pill.stage == .locked {
            show(pill.stage)
        }
    }

    /// Stops listening without anyone waiting for it.
    private func drop(_ dictation: Dictation) {
        dictation.speech.close()
        devices.async { [microphone] in microphone.stop() }
        engine.cancel()
    }

    // MARK: Showing

    /// The key is held for real, so what the last dictation left behind goes now, and not at the first touch:
    /// that may be a shortcut.
    private func show(_ stage: TypingPill.Stage) {
        guard let current else {
            return
        }
        dropNote()
        current.isShown = true
        guard let problem = current.problem else {
            pill.stage = stage
            return
        }
        if stage == .locked {
            over(with: problem)
        } else {
            // In place of listening. The key may still turn out to be a shortcut, which takes it away again.
            show(problem)
        }
    }

    private func show(_ note: TypingPill.Note) {
        pill.stage = .note(note)
        noteTimer?.cancel()
        noteTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(note.seconds))
            if !Task.isCancelled {
                self?.dropNote()
            }
        }
    }

    /// Also lets go of what was kept for another try.
    private func dropNote() {
        noteTimer?.cancel()
        failed = nil
        if case .note = pill.stage {
            pill.stage = .away
        }
    }

    /// The pill's button to cancel, and a note's to close it.
    private func cancelled() {
        if flow.isIdle {
            dropNote()
        } else {
            send(.cancelRequested)
        }
    }

    private func act(on note: TypingPill.Note) {
        switch note {
        case .failed:
            send(.retryRequested)
        case .needsMicrophone:
            dropNote()
            openMicrophoneSettings()
        case .needsModel, .preparing:
            dropNote()
            openModelSettings()
        case .copied, .silent:
            dropNote()
        }
    }

    // MARK: Ending

    private func cancel() {
        work?.cancel()
        work = nil
        guard let dictation = current else {
            return
        }
        current = nil
        drop(dictation)
        // A key that was only touched leaves an older note as it is.
        if dictation.isShown {
            dropNote()
            pill.stage = .away
        }
    }

    /// The dictation has come to its end, with a note if no text went in.
    private func over(with note: TypingPill.Note? = nil) {
        current = nil
        work = nil
        if let note {
            show(note)
        } else {
            pill.stage = .away
        }
        send(.done)
    }

    private func finish() {
        guard let dictation = current else {
            send(.done)
            return
        }
        guard dictation.problem == nil else {
            // Its note is there, and goes in its own time.
            drop(dictation)
            current = nil
            send(.done)
            return
        }
        pill.stage = .working
        dictation.length = HostClock.now - dictation.begunAt
        work = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.tail))
            guard self?.current === dictation else {
                return
            }
            await self?.stopMicrophone()
            dictation.speech.close()
            await self?.transcribe(dictation)
        }
    }

    /// Once more with what was heard, from the start.
    private func retry() {
        guard let dictation = failed else {
            send(.done)
            return
        }
        noteTimer?.cancel()
        failed = nil
        current = dictation
        // The model or the words may be others by now.
        if case .ready(let job) = readiness(dictation.job?.language ?? settings.typingLanguage) {
            dictation.job = job
        }
        guard let job = dictation.job else {
            over()
            return
        }
        pill.stage = .working
        engine.start(job)
        dictation.speech.sendToEngine()
        work = Task { [weak self] in await self?.transcribe(dictation) }
    }

    /// Returns once all that was heard is on its way to the engine.
    private func stopMicrophone() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            devices.async { [microphone] in
                microphone.stop()
                continuation.resume()
            }
        }
    }

    /// Waits for the text and puts it in. After every wait it may have been cancelled.
    private func transcribe(_ dictation: Dictation) async {
        guard dictation === current else {
            return
        }
        if let problem = dictation.problem {
            over(with: problem)
            return
        }
        let silent: TypingPill.Note? = dictation.loudest == 0 && dictation.length >= Self.silence ? .silent : nil
        guard !dictation.speech.isEmpty else {
            // The model may still be loading, and there is nothing to wait for.
            engine.cancel()
            over(with: silent)
            return
        }
        let lines: [LiveLine]
        do {
            lines = try await everythingSaid(in: dictation)
        } catch {
            guard dictation === current else {
                return
            }
            logger.error("Couldn't make text of a dictation: \(error.localizedDescription, privacy: .public)")
            over(with: .failed)
            failed = dictation
            return
        }
        guard dictation === current else {
            return
        }
        let language = dictation.job?.language ?? settings.typingLanguage
        let text = TypedText.text(of: lines.map(\.text), language: language, terms: settings.glossary.replacements)
        guard !text.isEmpty else {
            over(with: silent)
            return
        }
        await put(text, of: dictation, language: language)
    }

    /// The helper quits when it is idle, which can be just as the key is pressed. It is started again then:
    /// what was said meanwhile is all here.
    private func everythingSaid(in dictation: Dictation) async throws -> [LiveLine] {
        do {
            return try await engine.finish()
        } catch EngineError.crashed where dictation === current {
            guard let job = dictation.job else {
                throw EngineError.crashed
            }
            engine.start(job)
            dictation.speech.sendToEngine()
            return try await engine.finish()
        }
    }

    private func put(_ text: String, of dictation: Dictation, language: String) async {
        let before = await paster.contextBefore()
        guard dictation === current else {
            return
        }
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let sinceLast = lastTyped.flatMap { $0.app == app ? HostClock.now - $0.at : nil }
        let isIn = await paster.paste(TypedText.spaced(text, after: before, sinceLast: sinceLast, language: language))
        if isIn, let app {
            lastTyped = (app, HostClock.now)
        }
        guard dictation === current else {
            return
        }
        over(with: isIn ? nil : .copied)
    }
}

extension TypingPill.Note {
    /// How long it stays: longer when there is something to do about it.
    fileprivate var seconds: Double {
        switch self {
        case .copied, .silent, .preparing: 3
        case .failed, .needsMicrophone, .needsModel: 8
        }
    }
}

/// One dictation, from the press of the key until its text is in.
@MainActor
private final class Dictation {
    let speech: HeardSpeech
    let begunAt = HostClock.now
    /// What it is heard with; nil when something is missing for that.
    var job: LiveJob?
    /// Why nothing will come of it.
    var problem: TypingPill.Note?
    /// The pill or a note came up for it.
    var isShown = false
    /// The loudest level so far.
    var loudest: Float = 0
    /// How long it listened, in seconds.
    var length = 0.0

    init(_ job: LiveJob?, engine: any TypingEngine, problem: TypingPill.Note? = nil) {
        self.job = job
        self.problem = problem
        speech = HeardSpeech(engine: engine)
    }
}

/// What was heard in one dictation. It goes straight from the microphone's thread to the engine, and is kept
/// for another try. The engine listens to one dictation at a time, so once this is closed nothing late may
/// reach it: it would end up in the next one.
private final class HeardSpeech: Sendable {
    private struct State {
        var samples: [Float] = []
        /// The engine has begun, so what comes goes there at once.
        var isSending = false
        var isClosed = false
    }

    private static let sampleRate = 16_000
    /// Samples sent at once when there are many: a second.
    private static let batch = 16_000

    private let engine: any TypingEngine
    private let state = Mutex(State())

    init(engine: any TypingEngine) {
        self.engine = engine
    }

    var isClosed: Bool { state.withLock { $0.isClosed } }
    var isEmpty: Bool { state.withLock { $0.samples.isEmpty } }

    func add(_ samples: [Float]) {
        state.withLock { state in
            guard !state.isClosed else {
                return
            }
            let first = state.samples.count
            state.samples += samples
            if state.isSending {
                send(samples[...], first: first)
            }
        }
    }

    /// The engine has just begun: it gets all there is, and from now on whatever comes.
    func sendToEngine() {
        state.withLock { state in
            state.isSending = true
            for first in stride(from: 0, to: state.samples.count, by: Self.batch) {
                send(state.samples[first..<min(first + Self.batch, state.samples.count)], first: first)
            }
        }
    }

    /// Nothing is added after this returns.
    func close() {
        state.withLock { $0.isClosed = true }
    }

    private func send(_ samples: ArraySlice<Float>, first: Int) {
        engine.send(Array(samples), start: Double(first) / Double(Self.sampleRate))
    }
}
