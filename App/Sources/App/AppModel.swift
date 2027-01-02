import AppKit
import AVFoundation
import Foundation
import Observation
import TactAudio
import TactCore
import TactEngineKit

/// Builds and owns the app's services. Views get them through the SwiftUI environment.
@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    let library: Library
    let queue: ProcessingQueue
    let recorder: RecorderController
    /// The text of what is being said, while recording.
    let live: LiveTranscript
    private let liveCapture: LiveCapture
    /// The global shortcut that starts and stops a recording.
    let hotkey: Hotkey
    let models: ModelStore
    let neuralEngine: NeuralEngineStore
    let engine: EngineClient
    let voices: VoiceTeacher
    /// People's page that teaches voices from an audio file: it stays as it was while another page shows.
    let fileTeaching: TeachingSession
    let listener = VoiceListener()
    let uploader: Uploader
    let plugins: PluginRunner
    let summarizer: Summarizer
    private let network = NetworkWatch()
    let presentation = PresentationMode()
    /// Live text and Presentation Mode, for each meeting.
    let switches: MeetingSwitches
    let access = RecordingAccess()
    /// Words typed by voice into any app, as long as a key is held.
    let typing: VoiceTypingController
    /// What typing into other apps needs from macOS.
    var accessibility: AccessibilityAccess { typing.access }
    /// A recording begins or is over, for what is built after the services.
    @ObservationIgnored var onRecordingChange: ((Bool) -> Void)?

    /// Old Tact uses the same folder (lowercase `recordings`, `models`), so new folder names must not
    /// collide with them on a case-insensitive disk.
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Tact", isDirectory: true)
    }()

    init() throws {
        let settings = AppSettings()
        let db = try AppDatabase.open(at: Self.support.appendingPathComponent("Library.sqlite"),
                                      summaryFolder: settings.summaryFolderID, presentation: AppSettings.presentation())
        let library = Library(db: db)
        if library.hasReadRecordings {
            settings.settlePlaces(in: library.folders)
        }
        try library.seedIfEmpty(language: settings.appLanguage)
        // Tact opens without this too: with no room on the disk the name waits for the next launch.
        try? library.nameMe(settings.appLanguage)

        let liveEngine = LiveEngineClient()
        let typingEngine = TypingEngineClient()
        let engine = EngineClient { liveEngine.isRunning || typingEngine.isRunning }
        let models = ModelStore(
            directory: Self.support.appendingPathComponent("Transcription Models", isDirectory: true),
            speakerDirectory: Self.support.appendingPathComponent("Speaker Models", isDirectory: true),
            engine: engine
        )
        let neuralEngine = NeuralEngineStore(models: models, settings: settings, engine: engine)
        let switches = MeetingSwitches(library: library, settings: settings)
        let queue = ProcessingQueue(library: library, engine: engine) { [settings, models, neuralEngine] in
            Self.transcription(settings, models, neuralEngine)
        }
        self.settings = settings
        self.library = library
        self.hotkey = Hotkey(settings: settings)
        self.switches = switches
        // Each copy of Tact keeps its plugins' keys under its own name in the Keychain.
        let secrets = KeychainPluginSecrets(service: (Bundle.main.bundleIdentifier ?? "Kryptic.Tact") + ".plugins")
        self.plugins = PluginRunner(library: library, secrets: secrets)
        self.summarizer = Summarizer(library: library, secrets: secrets)
        self.models = models
        self.neuralEngine = neuralEngine
        self.engine = engine
        self.queue = queue
        self.typing = Self.voiceTyping(settings, models, neuralEngine, queue, typingEngine)
        let audio = Self.support.appendingPathComponent("Meeting Audio", isDirectory: true)
        self.uploader = Uploader(library: library, queue: queue, audioDirectory: audio)
        let liveCapture = LiveCapture(engine: liveEngine, library: library, queue: queue) { [settings, neuralEngine, switches] meetingID in
            Self.makesText(settings, neuralEngine, isShown: switches.showsLive(in: meetingID))
        } typingExplainsCrash: {
            typingEngine.explainsCrash
        }
        self.liveCapture = liveCapture
        self.live = liveCapture.transcript
        self.recorder = RecorderController(
            library: library, queue: queue, settings: settings, live: liveCapture, recordingsDirectory: audio
        )
        self.voices = VoiceTeacher(
            library: library,
            engine: engine,
            sourcesDirectory: Self.support.appendingPathComponent("Voice Sources", isDirectory: true),
            language: { .current }, copyAudio: FileCopy.copy
        )
        self.fileTeaching = TeachingSession(teacher: voices)
        connectQueue()
        connectSummaries()
        tellFailures()
        connectModels()
        connectSwitches()
        typing.openMicrophoneSettings = { [access] in access.allowMicrophone() }
    }

    /// What transcripts are made with now, and live text; nil while no model is ready.
    private static func transcription(
        _ settings: AppSettings, _ models: ModelStore, _ neuralEngine: NeuralEngineStore
    ) -> ProcessingQueue.Context? {
        // A model removed from disk makes recordings wait rather than fail.
        guard models.isReady(modelID: settings.modelID), !neuralEngine.isPreparing,
              let directory = models.modelDirectory(for: settings.modelID) else {
            return nil
        }
        return .init(
            modelID: settings.modelID,
            modelDirectory: directory.path,
            encoderDirectory: neuralEngine.encoderDirectory,
            languageName: { Languages.name($0) },
            terms: settings.glossary.replacements,
            words: settings.glossary.words,
            usesHotwords: ModelCatalog.info(settings.modelID).usesHotwords
        )
    }

    /// Voice typing hears with the model transcripts are made with.
    private static func voiceTyping(
        _ settings: AppSettings, _ models: ModelStore, _ neuralEngine: NeuralEngineStore, _ queue: ProcessingQueue,
        _ engine: any TypingEngine
    ) -> VoiceTypingController {
        VoiceTypingController(settings: settings, access: AccessibilityAccess(), engine: engine) { [models, neuralEngine, queue] language in
            if let job = queue.typingJob(language: language) {
                return .ready(job)
            }
            // It is all there, and macOS gets it ready for this Mac.
            let isPreparing = models.isInstalled(settings.modelID) && neuralEngine.isPreparing
            return .missing(isPreparing ? .preparing : .needsModel)
        }
    }

    /// Whether a recording gets live text now.
    private static func makesText(_ settings: AppSettings, _ neuralEngine: NeuralEngineStore, isShown: Bool) -> Bool {
        LiveRule(
            isOff: settings.liveTextOff,
            isShown: isShown,
            usesNeuralEngine: neuralEngine.encoderDirectory != nil,
            savesPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        ).makesText
    }

    /// New or removed models, and the Neural Engine once it is prepared, let waiting recordings start.
    private func connectModels() {
        let modelsChanged = { [weak queue, weak neuralEngine, weak liveCapture] in
            queue?.kick()
            neuralEngine?.prepare()
            // A recording that began without a model. One that is being prepared now comes by `onChange` below.
            liveCapture?.follow()
        }
        models.onChange = modelsChanged
        settings.onModelChange = modelsChanged
        models.wasPrepared = { [weak neuralEngine] _ in neuralEngine?.wasPrepared ?? true }
        neuralEngine.onChange = { [weak queue, weak liveCapture] in
            queue?.kick()
            // A recording that began while it was being prepared.
            liveCapture?.follow()
        }
    }

    /// A switch of the meeting being recorded changes the recording, there and then.
    private func connectSwitches() {
        switches.onChange = { [weak self] in
            guard let self else {
                return
            }
            liveCapture.follow()
            if recorder.isRecording {
                applyPresentation(recording: true)
            }
        }
        presentation.onFailure = { [switches] in switches.setPresentation(false, in: $0) }
    }

    /// Presentation Mode of the meeting the recording started as, for as long as it runs.
    private func applyPresentation(recording: Bool) {
        let meetingID = recorder.startedAs
        presentation.apply(hides: recording && switches.presentation(in: meetingID), for: meetingID)
    }

    /// Files are named in the app's language and the way Settings says, and it says how long is asked about a recording.
    private func connectQueue() {
        queue.appLanguage = settings.appLanguage
        queue.defaultFileName = settings.fileName
        queue.answerTime = settings.questionTime.seconds
        settings.onQuestionTimeChange = { [weak queue] in queue?.answerTime = $0.seconds }
        settings.onFileNameChange = { [weak queue] template in
            queue?.defaultFileName = template
        }
    }

    /// The app's language reaches the files Tact writes. Summaries are named after their transcripts'
    /// files and follow them.
    private func connectSummaries() {
        settings.onLanguageChange = { [weak queue, weak summarizer, library] language in
            queue?.appLanguage = language
            summarizer?.appLanguage = language
            try? library.nameMe(language)
        }
        summarizer.appLanguage = settings.appLanguage
        summarizer.languageName = { Languages.name($0) }
        summarizer.glossary = { [settings] in settings.glossary.words }
        // A model on this Mac takes the memory and the GPU that a recording and its transcript need.
        summarizer.macIsFree = { [weak recorder, weak queue] in
            recorder?.isRecording != true && queue?.current == nil
        }
        summarizer.isTranscribing = { [weak queue] in queue?.current?.recordingID == $0 }
        summarizer.transcriptFileName = { [weak queue] recording, languageName in
            queue?.fileName(for: recording, languageName: languageName) ?? "\(recording.title).md"
        }
        // A new title or a speaker's new name reaches the summary's file after the transcript's.
        queue.onExport = { [weak summarizer] id, languageName in
            summarizer?.follow(id, languageName: languageName)
        }
        queue.onMeetingChange = { [weak summarizer] id, languageName in
            summarizer?.moved(id, languageName: languageName)
        }
        connectSummaryRules()
    }

    /// What goes wrong while nobody is looking is a notification, which opens the note.
    private func tellFailures() {
        summarizer.onFailure = { [library] id, plugin, failure in
            let title = library.row(id)?.title ?? plugin.name
            Notifier.post(title: tr("Couldn't make a summary", "요약을 만들지 못했어요"),
                          body: "\(title) · \(plugin.name): \(SummaryView.reason(failure))", note: id)
        }
        queue.onFailure = { [library] id, reason in
            guard let title = library.row(id)?.title else {
                return
            }
            Notifier.post(title: tr("Couldn’t transcribe", "변환하지 못했어요"), body: "\(title): \(ErrorText.show(reason))", note: id)
        }
        queue.onUnsaved = { [library] id in
            guard let title = library.row(id)?.title else {
                return
            }
            Notifier.post(title: tr("Couldn’t save the transcript", "변환한 대화를 저장하지 못했어요"),
                          body: tr("\(title): Free up some space, and Tact will save it.", "\(title): 저장 공간을 확보하면 바로 저장해요."),
                          note: id)
        }
        queue.onUnsavedEnd = { written in
            let safe = tr("Your audio is safe.", "오디오는 안전하게 남아 있어요.")
            let rest: String = if case .refused(let reason) = written {
                ErrorText.show(reason)
            } else {
                tr("Free up some space, and Tact will save it.", "저장 공간을 확보하면 바로 저장해요.")
            }
            Notifier.post(title: tr("Tact couldn't save the recording", "녹음을 저장하지 못했어요"), body: "\(safe) \(rest)")
        }
    }

    /// Summaries that are asked for without the button: by a meeting's rule, or the one in Settings for
    /// recordings without a meeting. Only while plugins are on.
    private func connectSummaryRules() {
        summarizer.defaultRule = { [settings] in settings.summaryRule }
        summarizer.transcriptFolderID = { [settings] in settings.transcriptFolderID }
        summarizer.isEnabled = { [settings] in settings.pluginsEnabled }
        // What a rule asks for waits while the Mac has no way to the network.
        summarizer.isOnline = { [network] in network.isOnline }
        summarizer.networkLosses = { [network] in network.losses }
        network.onPath = { [weak summarizer] in summarizer?.lookAgain() }
        settings.onSummaryRuleChange = { [weak summarizer] in
            summarizer?.checkWaiting()
        }
        settings.onPluginsChange = { [weak summarizer] isOn in
            if !isOn {
                summarizer?.stopAllWaiting()
            }
        }
        plugins.onChange = { [weak summarizer] old in
            summarizer?.pluginChanged(from: old)
        }
        // A first transcript starts the rule; a new title or a speaker's name may be what it waited for.
        queue.onChange = { [weak summarizer] id, first in
            if first {
                summarizer?.transcribed(id)
            } else {
                summarizer?.check(id)
            }
        }
    }

    func launch() {
        presentation.restoreAfterCrash()
        recorder.onActiveChange = { [weak self, listener] active in
            self?.applyPresentation(recording: active)
            self?.onRecordingChange?(active)
            // The mic would record it.
            if active {
                listener.stop()
            }
        }
        typing.follow()
        moveOldEncoder()
        measureRecoveredAudio()
        // As it was left: the queue gives one that never got its Stop a mode for now. On a full disk it comes later.
        queue.onRecovered = { [weak self] recording in
            self?.settleRecovered(recording)
            self?.measure(recording)
        }
        // Cut short, the last one never got its Stop: it is under Record all the same, with its Transcribe button.
        if let cutShort = library.recordings.first(where: { $0.status == .recording }) {
            settings.lastRecording.saved(cutShort.id)
        }
        queue.start()
        neuralEngine.prepare()
        models.finishNeuralEngine(modelID: settings.modelID)
        models.resumeUnfinished()
        queue.saveMissingFiles { Languages.name($0) }
        summarizer.saveMissingFiles()
        network.start()
        summarizer.checkWaiting()
        Task { [library] in
            await library.addMissingBookmarks()
            await library.indexTexts()
        }
        deleteVoiceAudio()
        deleteUnusedAudio()
        Task {
            // Tact can stay open for weeks.
            while true {
                deleteExpiredAudio()
                try? await Task.sleep(for: .seconds(6 * 3_600))
            }
        }
        watchReturns()
    }

    /// The Mac waking from sleep is a return, and so are its display waking and the Mac being unlocked: a Mac
    /// that is kept awake never sleeps while the user is away.
    private func watchReturns() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.queue.userIsBack()
                self?.queue.saveMissingFiles { Languages.name($0) }
                self?.summarizer.saveMissingFiles()
                self?.summarizer.lookAgain()
                self?.deleteExpiredAudio()
            }
        }
        watchDrives(workspace)
        // macOS has no public name for the unlocking.
        let unlocked = Notification.Name("com.apple.screenIsUnlocked")
        let others: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.screensDidWakeNotification), (DistributedNotificationCenter.default(), unlocked),
        ]
        for (center, name) in others {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.queue.userIsBack()
                    self?.summarizer.lookAgain()
                }
            }
        }
    }

    /// Earlier versions kept the encoder with the GPU version and had a switch for it, on unless turned off.
    private func moveOldEncoder() {
        let key = "usesNeuralEngine"
        let usedNeuralEngine = UserDefaults.standard.object(forKey: key) as? Bool ?? true
        let modelID = models.moveOldEncoder(modelID: settings.modelID, usedNeuralEngine: usedNeuralEngine)
        if modelID != settings.modelID {
            settings.modelID = modelID
        }
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// A recording cut short by a crash or power loss never got its length. Read it from the audio,
    /// which stays readable up to the crash, so the list shows it and it can be transcribed.
    private func measureRecoveredAudio() {
        for recording in library.recordings where recording.duration == 0 && !recording.transcribed && recording.status == .waiting {
            measure(recording)
        }
    }

    private func measure(_ recording: Recording) {
        let url = recording.micURL
        Task {
            let seconds = await Task.detached(priority: .utility) {
                AVAudioFile.duration(of: url)
            }.value
            guard seconds > 0 else {
                return
            }
            try? library.update(recording.id) { $0.duration = seconds }
        }
    }

    /// An automatic recording that was cut short is kept as online, since what the Mac played wasn't
    /// counted. Counts it now, by the same rule as Stop: a silent system track goes.
    private func settleRecovered(_ recording: Recording) {
        guard recording.mode == .auto, recording.hasSystemTrack else {
            return
        }
        let url = recording.systemURL
        Task {
            let sound = await Task.detached(priority: .utility) {
                TrackWriter.sound(in: url, enough: MeetingMode.onlineSeconds)
            }.value
            guard let sound else {
                return
            }
            var isSilent = false
            do {
                try library.update(recording.id) {
                    // Being transcribed already: its tracks stay as they are.
                    guard $0.status == .waiting, !$0.transcribed else {
                        return
                    }
                    $0.mode = .auto
                    $0.settleMode(long: sound.long, all: sound.all)
                    isSilent = !$0.hasSystemTrack
                }
            } catch {
                return
            }
            if isSilent {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Audio is deleted after the chosen number of days; transcripts are kept forever.
    func deleteExpiredAudio() {
        let expired = RetentionPolicy.expiredAudio(
            in: library.recordings,
            keepDays: settings.keepRecordings.days,
            now: Date()
        ) { recording in
            try? URL(fileURLWithPath: recording.audioDirectory).resourceValues(forKeys: [.creationDateKey]).creationDate
        }
        for recording in expired {
            try? FileManager.default.removeItem(atPath: recording.audioDirectory)
            // One that couldn't be deleted is tried again next time.
            if !FileManager.default.fileExists(atPath: recording.audioDirectory) {
                try? library.update(recording.id) { $0.audioDeleted = true }
            }
        }
    }

    /// Runs at launch only, before any recording or upload can be starting.
    private func deleteUnusedAudio() {
        guard library.hasReadRecordings else {
            return
        }
        let audio = Self.support.appendingPathComponent("Meeting Audio", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: audio.path)) ?? []
        for name in RetentionPolicy.unusedAudioFolders(names, recordings: library.recordings) {
            try? FileManager.default.removeItem(at: audio.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Voices keep a voice print only. Removes the samples earlier versions saved, and a copied
    /// file that was still being taught from when Tact quit.
    private func deleteVoiceAudio() {
        for name in ["Voice Clips", "Voice Sources"] {
            try? FileManager.default.removeItem(at: Self.support.appendingPathComponent(name, isDirectory: true))
        }
    }
}

private extension AppModel {
    /// A drive was connected: files that belong in a folder on it can be written now.
    func watchDrives(_ workspace: NotificationCenter) {
        workspace.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.queue.saveMissingFiles { Languages.name($0) }
                self?.summarizer.saveMissingFiles()
            }
        }
    }
}
