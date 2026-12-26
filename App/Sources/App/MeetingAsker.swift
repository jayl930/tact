import AppKit
import Observation
import TactAudio
import TactCore

/// Asks to record when a meeting starts in another app, and says when the one being recorded is over.
/// `MeetingPrompts` decides when; this gives it what it needs to know, and does what the card is told.
@MainActor
@Observable
final class MeetingAsker {
    /// What the card asks. Kept while it fades away, so it doesn't change on its way out.
    private(set) var shown: MeetingPrompts.Prompt?
    /// Whether it still asks.
    private(set) var isAsking = false
    /// The saved meeting Record starts; nil is a new one.
    private(set) var meetingID: UUID?
    /// How long the recording was when the question about its end was answered.
    private(set) var stoppedAt: Double?
    /// The name of the recording whose meeting is over.
    private(set) var endedTitle = ""
    /// The list of meetings is open on the card. Neither it nor the pointer lets the card leave.
    var listShown = false { didSet { holdOrLetGo() } }
    var pointerIsOn = false { didSet { holdOrLetGo() } }

    /// The card has faded in: false while its panel is away, so each arrival starts unseen.
    var cardIsIn = false

    /// The question came, changed or went.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let recorder: RecorderController
    @ObservationIgnored private let switches: MeetingSwitches
    @ObservationIgnored private let popover: PopoverModel
    @ObservationIgnored private let watcher = MicrophoneWatcher()
    @ObservationIgnored private var isWatching = false
    /// Every app that uses a microphone, as the watcher last said.
    @ObservationIgnored private var microphoneUsers: Set<String> = []
    @ObservationIgnored private var prompts = MeetingPrompts()
    @ObservationIgnored private var due: Task<Void, Never>?

    init(app: AppModel, popover: PopoverModel) {
        settings = app.settings
        library = app.library
        recorder = app.recorder
        switches = app.switches
        self.popover = popover
        settings.onAsksToRecordChange = { [weak self] in self?.follow() }
        app.onRecordingChange = { [weak self] active in self?.recordingChanged(active) }
        // Core Audio may have dropped what it was asked to tell while the Mac slept.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchAgain() }
        }
        follow()
    }

    // MARK: Watching

    /// Follows the settings. Switched off, nothing is watched at all.
    private func follow() {
        if settings.asksToRecord, !isWatching {
            watch()
        } else if !settings.asksToRecord, isWatching {
            isWatching = false
            watcher.stop()
            microphoneUsers = []
            prompts = MeetingPrompts()
            prompts.recording(recorder.isRecording, at: HostClock.now)
            settle()
        } else {
            readMicrophone()
        }
    }

    private func watch() {
        isWatching = true
        watcher.start { [weak self] apps in
            // Not a Task: these have to arrive in the order they happened.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.microphoneChanged(apps) }
            }
        }
    }

    private func watchAgain() {
        guard isWatching else {
            return
        }
        watcher.stop()
        watch()
    }

    private func microphoneChanged(_ apps: Set<String>) {
        // One that was on its way when the switch was turned off.
        guard isWatching else {
            return
        }
        microphoneUsers = apps
        readMicrophone()
    }

    private func readMicrophone() {
        let safariIsOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: MeetingApps.safari).isEmpty
        let apps = microphoneUsers.compactMap { MeetingApps.app(for: $0, safariIsOpen: safariIsOpen) }
        prompts.microphone(usedBy: Set(apps).subtracting(settings.unaskedApps), at: HostClock.now)
        settle()
    }

    private func recordingChanged(_ active: Bool) {
        prompts.recording(active, at: HostClock.now)
        settle()
    }

    private func holdOrLetGo() {
        prompts.hold(listShown || pointerIsOn, at: HostClock.now)
        settle()
    }

    // MARK: Asking

    /// Nothing to ask before Tact can record, nor about a meeting whose screen is shown to others. That is
    /// decided as the card comes: a meeting picked on it doesn't take it away.
    private var canAskToRecord: Bool {
        guard popover.isSetUp else {
            return false
        }
        return isAsking && shown == prompts.prompt || !switches.presentation(in: guessedMeetingID)
    }

    /// The saved meeting that is usually held about now.
    private var guessedMeetingID: Meeting.ID? {
        let guess = MeetingGuess.meetingID(at: Date(), in: library.recordings)
        return library.meetings.first { $0.id == guess }?.id
    }

    /// Shows what the rules say now, and comes back when they have something new to say.
    private func settle() {
        if case .started = prompts.prompt, !canAskToRecord {
            prompts.dismiss()
        }
        let prompt = prompts.prompt
        if isAsking != (prompt != nil) || (prompt != nil && prompt != shown) {
            if shown == .ended, prompt != .ended {
                stoppedAt = recorder.elapsed
            }
            if let prompt {
                prepare(prompt)
                shown = prompt
            }
            isAsking = prompt != nil
            if listShown {
                listShown = false
            }
            onChange?()
        }
        waitForNextChange()
    }

    private func prepare(_ prompt: MeetingPrompts.Prompt) {
        switch prompt {
        case .started:
            meetingID = guessedMeetingID
        case .ended:
            endedTitle = recorder.active?.title ?? ""
            stoppedAt = nil
        }
    }

    private func waitForNextChange() {
        due?.cancel()
        guard let next = prompts.nextChange else {
            due = nil
            return
        }
        due = Task { [weak self] in
            // A little late rather than a little early, which would only wait again.
            try? await Task.sleep(for: .seconds(max(0, next - HostClock.now) + 0.02))
            guard !Task.isCancelled, let self else {
                return
            }
            prompts.advance(to: HostClock.now)
            settle()
        }
    }

    // MARK: Answers

    /// The recording so far, or how long it was once it is stopped.
    var length: Double { stoppedAt ?? recorder.elapsed }

    func pick(_ meeting: Meeting?) {
        meetingID = meeting?.id
    }

    func record() {
        dismiss()
        popover.recordCall(in: meetingID)
    }

    func stop() {
        dismiss()
        recorder.stop()
    }

    /// Not this meeting; at its end, keep recording.
    func dismiss() {
        prompts.dismiss()
        settle()
    }

    /// Never again for this app.
    func stopAsking(for app: String) {
        dismiss()
        settings.unaskedApps.append(app)
    }

    /// "Chrome", or its ID when it is no longer on this Mac.
    static func name(of app: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else {
            return app
        }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
