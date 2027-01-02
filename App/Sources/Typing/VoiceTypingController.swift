import AppKit
import AVFoundation
import os
import TactAudio
import TactCore
import TactEngineKit

/// Types what is said into whatever app is in front, for as long as the key is held. `TypingFlow` says what
/// the key means; this has it done: the microphone, the helper that makes the text, and the clipboard that
/// puts it in. Nothing that is heard is saved or written to the log.
///
/// Every dictation is an object of its own. A press is heard at once, and the finished ones wait in a list to be
/// typed in order. Whatever arrives late says which one it is of: one that is over changes nothing any more.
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
    private let engine: DictationEngine
    /// What a dictation in a language is heard with.
    private let readiness: (String) -> Readiness
    private let watcher = KeyWatcher()
    private let paster = TextPaster()
    private let microphone = DictationMicrophone()
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Typing")

    private var flow = TypingFlow()
    /// What is being heard.
    private var current: Dictation?
    /// Finished, and not typed yet. `work` makes the text of the first and puts it in.
    private var finished: [Dictation] = []
    private var work: Task<Void, Never>?
    /// What couldn't be made into text, until the note about it goes.
    private var failed: [Dictation] = []
    /// Why there was no text. It waits until nothing is heard or typed any more.
    private var note: TypingPill.Note?
    private var timer: Task<Void, Never>?
    /// The deadline that `timer` waits for.
    private var timerRings: Double?
    private var noteTimer: Task<Void, Never>?
    /// Where text last went in, and when.
    private var lastTyped: (app: pid_t, at: Double)?
    /// What no text field took, and since when it is on the clipboard.
    private var copied: (text: String, at: Double)?

    /// The end of a word comes after the key is let go: this much of what is heard then belongs to it, in seconds.
    private static let tail = 0.1
    /// Nothing heard for this long says something about the microphone. Shorter, it was only a try.
    private static let silence = 1.0

    init(
        settings: AppSettings, access: AccessibilityAccess, engine: any TypingEngine, readiness: @escaping (String) -> Readiness
    ) {
        self.settings = settings
        self.access = access
        self.engine = DictationEngine(engine)
        self.readiness = readiness
        settings.onTypingChange = { [weak self] in self?.follow() }
        access.onRefresh = { [weak self] in self?.follow() }
        watcher.onKeyDown = { [weak self] in self?.send(.keyDown, at: $0) }
        watcher.onKeyUp = { [weak self] in self?.send(.keyUp, at: $0) }
        watcher.onOtherKey = { [weak self] in self?.send(.otherKey, at: $0) }
        watcher.onEscape = { [weak self] in self?.giveUp(.escape) }
        watcher.onRelease = { [weak self] in self?.paster.modifiersAreUp() }
        paster.awaitRelease = { [weak self] in self?.watcher.awaitRelease(of: $0) ?? false }
        watcher.onLost = { [weak self] in
            // No key can end it any more. What was said until now isn't lost: it ends up on the clipboard.
            self?.send(.finishRequested)
            self?.access.refresh()
        }
        self.engine.onSpeaking = { [weak self] in self?.heard(isSpeaking: $0, in: $1) }
        pill.onCancel = { [weak self] in self?.giveUp(.cancelRequested) }
        pill.onFinish = { [weak self] in self?.send(.finishRequested) }
        pill.onAct = { [weak self] in self?.act(on: $0) }
        cancelWhenAway()
    }

    /// Watches the key, or stops that, as the settings and macOS allow it. Call it whenever they may have changed:
    /// it does nothing when all is as it should be, and tries again when watching didn't work. While System Settings is
    /// in front no key is watched, and pressing it does nothing.
    func follow() {
        let (isOn, mayListen) = (settings.typesByVoice, access.mayListen)
        let key = isOn && mayListen ? settings.typingKey : nil
        guard key != watcher.key else {
            return
        }
        switch KeyWatch.ending(wasWatching: watcher.key != nil, isOn: isOn, mayListen: mayListen) {
        case .untouched: break
        case .finished: send(.finishRequested)
        case .dropped: cancelAll()
        }
        guard let key else {
            watcher.stop()
            return
        }
        if !watcher.start(key) {
            logger.error("Can't watch the key for voice typing")
        }
        if !finished.isEmpty {
            // Said before the key was watched again. Esc can stop that too.
            watcher.goesOn()
        }
    }

    /// Nobody is there to talk, and the key's release may never be told.
    private func cancelWhenAway() {
        let leave: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelAll()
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

    /// `time`: when it happened, on `HostClock`. A key is told a moment after that.
    private func send(_ event: TypingFlow.Event, at time: Double = HostClock.now) {
        for effect in flow.handle(event, at: time) {
            perform(effect, at: time)
        }
        paster.heldKey = flow.isHeld ? watcher.key : nil
        setTimer()
    }

    /// Esc and the pill's ✕: drops what is being heard, or else all that isn't typed yet.
    private func giveUp(_ event: TypingFlow.Event) {
        if flow.isIdle {
            cancelFinished()
        } else {
            send(event)
        }
    }

    private func perform(_ effect: TypingFlow.Effect, at time: Double) {
        switch effect {
        case .begin: begin(at: time)
        case .showListening: show(.listening)
        case .showLocked: show(.locked)
        case .finish: finish(at: time)
        case .cancel: cancel()
        }
    }

    /// Wakes the flow at its deadline.
    private func setTimer() {
        guard flow.deadline != timerRings else {
            return
        }
        timer?.cancel()
        timerRings = flow.deadline
        guard let deadline = timerRings else {
            return
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline - HostClock.now)))
            guard let self, !Task.isCancelled else {
                return
            }
            timerRings = nil
            send(.tick)
        }
    }

    /// Has everything follow once a dictation has begun, is finished or is over.
    private func update() {
        serve()
        if work == nil, let next = finished.first {
            work = Task { [weak self] in await self?.write(next) }
        }
        if current == nil, finished.isEmpty {
            watcher.isOver()
        }
        showPill()
    }

    /// The engine works for one at a time. Whoever has to wait keeps all that is heard until then. So does a press
    /// that may still become a shortcut: no model is loaded for that.
    private func serve() {
        guard let next = finished.first ?? current, next.problem == nil, next !== current || next.stage != nil else {
            return
        }
        engine.serve(next)
    }

    // MARK: Listening

    private func begin(at time: Double) {
        let dictation = Dictation(begunAt: time)
        current = dictation
        let mayListen = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        switch mayListen ? readiness(settings.typingLanguage) : .missing(.needsMicrophone) {
        case .missing(let note):
            dictation.problem = note
        case .ready(let job):
            dictation.job = job
            pill.levels.reset()
            // Before the engine: the first word may be on its way.
            startMicrophone(for: dictation)
        }
        update()
    }

    private func startMicrophone(for dictation: Dictation) {
        microphone.start(for: dictation.speech, microphoneID: settings.microphoneID) { [weak self] levels in
            // Not a Task: these have to arrive in the order they were heard.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.heard(levels, in: dictation) }
            }
        } onFailure: { [weak self] message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.microphoneFailed(message, in: dictation) }
            }
        }
    }

    private func heard(_ levels: [Float], in dictation: Dictation) {
        let loudest = levels.max() ?? 0
        // Its last moments count too, when it is finished already.
        dictation.loudest = max(dictation.loudest, loudest)
        if dictation === current {
            pill.levels.add(levels)
        }
    }

    private func heard(isSpeaking: Bool, in dictation: Dictation) {
        if dictation === current {
            send(.speaking(isSpeaking))
        }
    }

    /// It didn't start, or went away in the middle. What was said until then is typed at once, and the note comes
    /// after it. Without that it comes as soon as the pill does, now if that is there, or when it is its turn to be
    /// typed.
    private func microphoneFailed(_ message: String, in dictation: Dictation) {
        logger.error("The microphone gives no sound: \(message, privacy: .public)")
        guard dictation.speech.isEmpty else {
            // With the key let go already, it lacks a tenth of a second at most.
            if dictation === current {
                dictation.isCutShort = true
                send(.finishRequested)
            }
            return
        }
        dictation.problem = .silent
        if dictation === current, let stage = dictation.stage {
            show(stage)
        }
    }

    /// It is over: nothing is heard for it any more, and the engine is free.
    private func drop(_ dictation: Dictation) {
        dictation.speech.close()
        microphone.stop(for: dictation.speech)
        engine.drop(dictation)
    }

    // MARK: Showing

    /// The key is held for real, so an old note goes now, and not at the first touch: that may be a shortcut.
    private func show(_ stage: TypingPill.Stage) {
        guard let current else {
            return
        }
        if case .note = pill.stage {
            dropNote()
        }
        current.stage = stage
        // A problem shows in place of listening. The key may still turn out to be a shortcut, which takes it away.
        note = current.problem ?? note
        serve()
        if stage == .locked, current.problem != nil || current.isCutShort {
            send(.finishRequested)
        }
        showPill()
    }

    /// What is being heard comes first, then that something is still to be typed, then why something wasn't.
    private func showPill() {
        // A key that was only touched leaves everything as it is.
        if let current, current.stage == nil {
            return
        }
        let stage: TypingPill.Stage = if let heard = current?.stage, current?.problem == nil {
            heard
        } else if current == nil, !finished.isEmpty {
            .working
        } else if let note = note ?? (failed.isEmpty ? nil : .failed) {
            .note(note)
        } else {
            .away
        }
        guard stage != pill.stage else {
            return
        }
        pill.stage = stage
        noteTimer?.cancel()
        if case .note(let note) = stage {
            noteTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(note.seconds))
                if !Task.isCancelled {
                    self?.dropNote()
                }
            }
        }
    }

    /// Takes away the note that shows, and with the one about what failed also what was kept for another try.
    private func dropNote() {
        noteTimer?.cancel()
        if note == nil {
            failed = []
        }
        note = nil
        if case .note = pill.stage {
            pill.stage = .away
        }
        showPill()
    }

    private func act(on note: TypingPill.Note) {
        switch note {
        case .failed:
            retry()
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
        guard let dictation = current else {
            return
        }
        current = nil
        drop(dictation)
        // Its problem showed in place of listening and goes with it.
        if dictation.stage != nil, note == dictation.problem {
            note = nil
        }
        update()
    }

    /// Nothing that is still to be typed goes in any more.
    private func cancelFinished() {
        work?.cancel()
        work = nil
        finished.forEach { drop($0) }
        finished = []
        update()
    }

    private func cancelAll() {
        send(.cancelRequested)
        cancelFinished()
    }

    private func finish(at time: Double) {
        guard let dictation = current else {
            return
        }
        current = nil
        if dictation.problem == nil {
            dictation.length = time - dictation.begunAt
            dictation.ending = Task { [microphone] in
                if await microphone.finish(dictation.speech, at: time + Self.tail) {
                    dictation.isCutShort = true
                }
                dictation.speech.close()
            }
            finished.append(dictation)
        } else {
            // Its note is there already, and goes in its own time.
            drop(dictation)
        }
        update()
    }

    /// The first of the list has come to its end, with a note if no text went in.
    private func over(with note: TypingPill.Note? = nil) {
        drop(finished.removeFirst())
        work = nil
        self.note = note ?? self.note
        update()
    }

    /// Once more with what was heard, from the start.
    private func retry() {
        // The key was just pressed, and the engine may already listen to that.
        guard flow.isIdle else {
            return
        }
        for dictation in failed {
            // The model or the words may be others by now.
            if case .ready(let job) = readiness(dictation.job?.language ?? settings.typingLanguage) {
                dictation.job = job
            }
            dictation.wasStartedAgain = false
        }
        finished += failed
        failed = []
        watcher.goesOn()
        update()
    }

    // MARK: Typing

    /// Waits for the text and puts it in. After every wait it may have been cancelled, and isn't in the list then.
    private func write(_ dictation: Dictation) async {
        await dictation.ending?.value
        guard dictation === finished.first else {
            return
        }
        let heardNothing = dictation.loudest == 0 && dictation.length >= Self.silence
        let silent: TypingPill.Note? = heardNothing || dictation.isCutShort ? .silent : nil
        guard dictation.problem == nil, !dictation.speech.isEmpty else {
            // The model may still be loading, and there is nothing to wait for.
            over(with: dictation.problem ?? silent)
            return
        }
        let lines: [LiveLine]
        do {
            lines = try await engine.everythingSaid(in: dictation)
        } catch {
            guard dictation === finished.first else {
                return
            }
            logger.error("Couldn't make text of a dictation: \(error.localizedDescription, privacy: .public)")
            failed.append(dictation)
            over()
            return
        }
        guard dictation === finished.first else {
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

    private func put(_ text: String, of dictation: Dictation, language: String) async {
        let before = await paster.contextBefore()
        guard dictation === finished.first else {
            return
        }
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let sinceLast = lastTyped.flatMap { $0.app == app ? HostClock.now - $0.at : nil }
        // Begun before the note about the last one could be seen: neither may push the other off the clipboard.
        let earlier = copied.flatMap { dictation.begunAt < $0.at ? $0.text + "\n" : nil } ?? ""
        let spaced = TypedText.spaced(text, after: before, sinceLast: sinceLast, language: language)
        let outcome = await paster.paste(spaced, orLeave: earlier + text)
        if outcome == .taken, let app {
            lastTyped = (app, HostClock.now)
        }
        // Cancelled, it isn't on the clipboard either.
        guard dictation === finished.first else {
            return
        }
        switch outcome {
        case .taken:
            over(with: dictation.isCutShort ? .silent : nil)
        case .left:
            copied = (earlier + text, HostClock.now)
            over(with: .copied)
        case .notPlaced:
            // The clipboard is the person's own now. The note offers to try again, with all that was said.
            failed.append(dictation)
            over()
        }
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
