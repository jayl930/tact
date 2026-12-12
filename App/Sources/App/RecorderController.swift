import Foundation
import Observation
import os
import TactAudio
import TactCore
import UserNotifications

/// What the popover is about to record: a saved meeting, or a new one, with per-recording overrides.
struct LaunchDraft: Equatable {
    var meetingID: UUID?
    var title: String
    var mode: MeetingMode
    var language: String
    var folderID: UUID?
    var attendeeIDs: [UUID]
}

/// Drives the recording state machine and the capture session, and files the result in the library.
@MainActor
@Observable
final class RecorderController {
    private(set) var flow = RecordingFlow()
    private(set) var active: LaunchDraft?
    private(set) var startedAt: Date?
    /// Paused time so far, for the timer.
    private(set) var pausedTotal: TimeInterval = 0
    private(set) var pausedSince: Date?
    private(set) var lastError: String?

    /// Called when a recording begins (Record pressed) and when it is over.
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let queue: ProcessingQueue
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let recordingsDirectory: URL
    @ObservationIgnored private var session: RecordingSession?
    @ObservationIgnored private var recordingID: UUID?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Recorder")

    init(library: Library, queue: ProcessingQueue, settings: AppSettings, recordingsDirectory: URL) {
        self.library = library
        self.queue = queue
        self.settings = settings
        self.recordingsDirectory = recordingsDirectory
    }

    var state: RecordingFlow.State { flow.state }
    var isRecording: Bool { flow.isActive }

    func elapsed(at now: Date) -> TimeInterval {
        guard let startedAt else {
            return 0
        }
        let pausedNow = pausedSince.map { now.timeIntervalSince($0) } ?? 0
        return max(0, now.timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }

    func start(_ draft: LaunchDraft) {
        guard state == .idle else {
            return
        }
        active = draft
        lastError = nil
        send(.startRequested)
    }

    func togglePause() {
        send(state == .paused ? .resumeRequested : .pauseRequested)
    }

    func stop() {
        send(.stopRequested)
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
    }

    private func perform(_ effect: RecordingFlow.Effect) {
        switch effect {
        case .startCapture:
            Task { await startCapture() }
        case .pauseCapture:
            session?.pause()
            pausedSince = Date()
        case .resumeCapture:
            session?.resume()
            if let since = pausedSince {
                pausedTotal += Date().timeIntervalSince(since)
            }
            pausedSince = nil
        case .stopCapture:
            Task { await stopCapture() }
        case .notify(let message):
            lastError = message
            Notifier.post(title: "Tact", body: ErrorText.show(message))
        case .finishRecording:
            active = nil
            startedAt = nil
            pausedTotal = 0
            pausedSince = nil
        }
    }

    private func startCapture() async {
        guard let draft = active else {
            return
        }
        let id = UUID()
        let directory = recordingsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        let session: RecordingSession
        do {
            session = try RecordingSession(options: .init(
                directory: directory,
                capturesSystemAudio: draft.mode.capturesSystemAudio,
                voiceProcessing: settings.usesVoiceCleanup(for: draft.mode),
                microphoneID: settings.microphoneID
            ))
            session.onEvent = { [weak self] event in
                Task { @MainActor in self?.handle(event) }
            }
            try await session.start()
        } catch {
            logger.error("Start failed: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: directory)
            send(.startFailed(error.localizedDescription))
            return
        }
        // Stop was pressed while the devices were starting: nothing worth keeping was recorded.
        guard state == .starting else {
            _ = await session.stop()
            try? FileManager.default.removeItem(at: directory)
            return
        }
        let startedAt = Date()
        do {
            try library.save(Recording(
                id: id,
                title: draft.title,
                meetingID: draft.meetingID,
                startedAt: startedAt,
                mode: draft.mode,
                language: draft.language,
                folderID: draft.folderID,
                attendeeIDs: draft.attendeeIDs,
                audioDirectory: directory.path,
                micFileName: RecordingSession.micURL(in: directory).lastPathComponent,
                hasSystemTrack: draft.mode.capturesSystemAudio
            ))
        } catch {
            logger.error("Could not save the new recording: \(error.localizedDescription, privacy: .public)")
            _ = await session.stop()
            try? FileManager.default.removeItem(at: directory)
            send(.startFailed(error.localizedDescription))
            return
        }
        self.session = session
        recordingID = id
        self.startedAt = startedAt
        send(.started)
    }

    private func stopCapture() async {
        guard let session, let id = recordingID else {
            send(.stopped)
            return
        }
        let summary = await session.stop()
        self.session = nil
        recordingID = nil
        let (status, reason) = QueuePolicy.statusAfterRecording(timing: settings.timing)
        do {
            try library.update(id) {
                $0.duration = summary.duration
                $0.status = status
                $0.waitReason = reason
            }
        } catch {
            logger.error("Could not save recording: \(error.localizedDescription, privacy: .public)")
        }
        if summary.micSeconds < summary.duration * 0.9 {
            Notifier.post(
                title: tr("Part of the recording is missing", "녹음 일부가 빠졌어요"),
                body: String(
                    format: tr("Only %.0f of %.0f minutes have microphone audio.", "전체 %2$.0f분 중 %1$.0f분만 마이크 소리가 녹음됐어요."),
                    summary.micSeconds / 60, summary.duration / 60
                )
            )
        }
        send(.stopped)
        queue.kick()
    }

    private func handle(_ event: RecordingSession.Event) {
        switch event {
        case .sourceStalled(let name):
            logger.warning("\(name, privacy: .public) stalled; restarting")
        case .sourceLost(let message):
            send(.captureLost(message))
        case .sourceSilent(let name):
            let source = name == "Microphone" ? tr("Microphone", "마이크") : tr("System audio", "시스템 오디오")
            Notifier.post(title: tr("\(source) is silent", "\(source) 소리가 들리지 않아요"), body: tr("Tact is recording but hears nothing. Check that it isn't muted.", "녹음하고 있지만 소리가 들어오지 않아요. 음소거되어 있는지 확인해 주세요."))
        }
    }
}

enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
