import AppKit
import DesignSystem
import Foundation
import Observation
import TactCore
import TactEngineKit

/// User preferences, stored in UserDefaults. Lists that belong to the library (folders, people) live in SQLite.
@MainActor
@Observable
final class AppSettings {
    enum Appearance: String, CaseIterable {
        case system, light, dark

        @MainActor var title: String {
            switch self {
            case .system: tr("System", "시스템")
            case .light: tr("Light", "라이트")
            case .dark: tr("Dark", "다크")
            }
        }
    }

    enum VoiceCleanup: String, CaseIterable {
        case off
        case hybrid
        case inPersonAndHybrid

        @MainActor var title: String {
            switch self {
            case .off: tr("Off", "끔")
            case .hybrid: MeetingMode.hybrid.title(.current)
            case .inPersonAndHybrid: tr("In person & hybrid", "대면·하이브리드")
            }
        }
    }

    enum KeepRecordings: Int, CaseIterable {
        case week = 7
        case twoWeeks = 14
        case month = 30
        case forever = 0

        @MainActor var title: String {
            switch self {
            case .week: tr("7 days", "7일")
            case .twoWeeks: tr("14 days", "14일")
            case .month: tr("30 days", "30일")
            case .forever: tr("Forever", "영구적으로")
            }
        }

        var days: Int? { self == .forever ? nil : rawValue }
    }

    /// How many minutes the question about a finished recording stays without being used.
    enum QuestionTime: Int, CaseIterable {
        case one = 1
        case three = 3
        case five = 5
        case ten = 10

        @MainActor var title: String { tr("\(rawValue) min", "\(rawValue)분") }
        var seconds: Double { Double(rawValue) * 60 }
    }

    private let defaults: UserDefaults

    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            applyAppearance()
        }
    }
    /// The language of Tact's own text. Follows the Mac once, at first launch.
    var appLanguage: AppLanguage {
        didSet {
            applyLanguage()
            // macOS draws its own panels (open a file, updates) in this language from the next launch.
            defaults.set([appLanguage.rawValue], forKey: "AppleLanguages")
        }
    }
    @ObservationIgnored var onLanguageChange: ((AppLanguage) -> Void)?
    /// Off at first: macOS turns every other app down by 8 dB while it cleans up the mic, and garbles the
    /// speakers' echo so the transcript repeats the other side in wrong words.
    var voiceCleanup: VoiceCleanup { didSet { defaults.set(voiceCleanup.rawValue, forKey: "voiceCleanup") } }
    /// The switches at the top of the popover, for "New meeting". A saved meeting has its own.
    var showsLive: Bool { didSet { defaults.set(showsLive, forKey: "showsLive") } }
    var presentation: Bool { didSet { defaults.set(presentation, forKey: Self.presentationKey) } }
    /// The cards of the popover show mode, language and save to under the people. Its arrow changes it for all of them.
    var showsCardSettings: Bool { didSet { defaults.set(showsCardSettings, forKey: "showsCardSettings") } }
    /// Where the live text's panel was put, how large it is, and whether it is folded.
    var drawerPlace: DrawerPlace { didSet { defaults.set(drawerPlace.stored, forKey: "liveDrawerPlace") } }
    /// The screen it was dragged to last (`NSScreen.displayID`); nil until then.
    var drawerScreenID: String? { didSet { defaults.set(drawerScreenID, forKey: "liveDrawerScreen") } }
    /// Not in Settings: no text is made while recording, and nothing about it shows.
    let liveTextOff: Bool
    /// Not in Settings: the live text is in screenshots and shared screens too, for QA.
    let capturesLiveText: Bool
    var timing: TranscriptionTiming { didSet { defaults.set(timing.rawValue, forKey: "timing") } }
    var keepRecordings: KeepRecordings { didSet { defaults.set(keepRecordings.rawValue, forKey: "keepRecordings") } }
    var questionTime: QuestionTime {
        didSet {
            defaults.set(questionTime.rawValue, forKey: "questionTime")
            onQuestionTimeChange?(questionTime)
        }
    }
    @ObservationIgnored var onQuestionTimeChange: ((QuestionTime) -> Void)?
    /// The mic to record from (`Microphone.id`); nil follows the Mac's own choice.
    var microphoneID: String? { didSet { defaults.set(microphoneID, forKey: "microphoneID") } }
    var modelID: String {
        didSet {
            defaults.set(modelID, forKey: "modelID")
            onModelChange?()
        }
    }
    /// The cards shown while the models download the first time were skipped or seen.
    var introSeen: Bool { didSet { defaults.set(introSeen, forKey: "introSeen") } }
    var introStarted: Bool { didSet { defaults.set(introStarted, forKey: "introStarted") } }
    /// The cards came up and were left halfway. They come back with the window, even once all is installed:
    /// allowing system audio reopens Tact in the middle of them.
    var introOpen: Bool { introStarted && !introSeen }
    /// Records from any app. `Hotkey` listens for it.
    var recordShortcut: Shortcut { didSet { defaults.set(recordShortcut.stored, forKey: "recordShortcut") } }
    /// On at first, so Tact is where people look for an app. Off, it lives in the menu bar alone.
    var showsInDock: Bool {
        didSet {
            defaults.set(showsInDock, forKey: Self.showsInDockKey)
            onShowsInDockChange?()
        }
    }
    @ObservationIgnored var onShowsInDockChange: (() -> Void)?
    private static let showsInDockKey = "showsInDock"
    private static let presentationKey = "presentationMode"
    /// Lets recordings that waited for a model start once one is picked.
    @ObservationIgnored var onModelChange: (() -> Void)?
    /// Words to spell the user's way, mostly remembered from corrections in transcripts.
    var glossary: Glossary { didSet { defaults.set(glossary.stored, forKey: "glossary") } }
    /// How files of recordings without a meeting are named, as `FileNameTemplate.stored`.
    var fileName: FileNameTemplate {
        didSet {
            defaults.set(fileName.stored, forKey: "fileName")
            onFileNameChange?(fileName)
        }
    }
    @ObservationIgnored var onFileNameChange: ((FileNameTemplate) -> Void)?
    /// On at first, so the page is there to be found; nothing is sent until a plugin is added. Off, Tact
    /// shows nothing about plugins or summaries.
    var pluginsEnabled: Bool {
        didSet {
            defaults.set(pluginsEnabled, forKey: "pluginsEnabled")
            onPluginsChange?(pluginsEnabled)
        }
    }
    @ObservationIgnored var onPluginsChange: ((Bool) -> Void)?
    /// Asks to record when a meeting starts in another app, and says when it is over. On at first.
    var asksToRecord: Bool {
        didSet {
            defaults.set(asksToRecord, forKey: "asksToRecord")
            onAsksToRecordChange?()
        }
    }
    /// The apps it never asks for, by bundle ID.
    var unaskedApps: [String] {
        didSet {
            defaults.set(unaskedApps, forKey: "unaskedApps")
            onAsksToRecordChange?()
        }
    }
    @ObservationIgnored var onAsksToRecordChange: (() -> Void)?
    /// What is said while a key is held is typed into whatever app is in front. Off at first: it needs the
    /// permission for Accessibility.
    var typesByVoice: Bool {
        didSet {
            defaults.set(typesByVoice, forKey: "typesByVoice")
            onTypingChange?()
        }
    }
    var typingKey: TypingKey {
        didSet {
            defaults.set(typingKey.rawValue, forKey: "typingKey")
            onTypingChange?()
        }
    }
    /// The language that is spoken then.
    var typingLanguage: String { didSet { defaults.set(typingLanguage, forKey: "typingLanguage") } }
    @ObservationIgnored var onTypingChange: (() -> Void)?
    /// The plugin a new summary is made with; nil, or one that is gone, is the first that is ready.
    var summaryPluginID: UUID? { didSet { defaults.set(summaryPluginID?.uuidString, forKey: "summaryPluginID") } }
    /// Where transcripts and summaries of recordings without a meeting are saved; nil, or a folder that
    /// is gone, keeps them in Tact.
    var transcriptFolderID: UUID? { didSet { defaults.set(transcriptFolderID?.uuidString, forKey: "transcriptFolderID") } }
    var summaryFolderID: UUID? { didSet { defaults.set(summaryFolderID?.uuidString, forKey: "summaryFolderID") } }
    /// The recording under Record in the popover. Kept here so one not looked at yet is still there after
    /// Tact was quit.
    var lastRecording: LastRecording { didSet { defaults.set(lastRecording.id?.uuidString, forKey: "lastRecording") } }
    /// Whether recordings made without a meeting get their summary by themselves, and what that waits
    /// for. By hand at first: a summary costs money. Each meeting has its own on the Meetings page.
    var summaryAuto: SummaryAuto {
        didSet {
            defaults.set(summaryAuto.rawValue, forKey: "summaryAuto")
            onSummaryRuleChange?()
        }
    }
    var summaryWait: SummaryWait {
        didSet {
            defaults.set(summaryWait.rawValue, forKey: "summaryWait")
            onSummaryRuleChange?()
        }
    }
    /// A recording that waits for its summary may have what the new rule asks.
    @ObservationIgnored var onSummaryRuleChange: (() -> Void)?

    /// The rule for recordings without a meeting. A meeting's rule takes its plugin from here when it
    /// names none.
    var summaryRule: SummaryRule {
        SummaryRule(auto: summaryAuto, wait: summaryWait, pluginID: summaryPluginID, folderID: summaryFolderID)
    }

    /// Before there was a choice, transcripts went to the first folder and summaries beside them. Whoever
    /// had folders then keeps that; for everyone else both start in Tact.
    func settlePlaces(in folders: [Folder]) {
        let key = "savePlacesSettled"
        guard !defaults.bool(forKey: key) else {
            return
        }
        if let first = folders.first {
            transcriptFolderID = first.id
            if !folders.contains(where: { $0.id == summaryFolderID }) {
                summaryFolderID = first.id
            }
        }
        defaults.set(true, forKey: key)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        appLanguage = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "")
            ?? .initial(preferredLanguages: Locale.preferredLanguages)
        voiceCleanup = VoiceCleanup(rawValue: defaults.string(forKey: "voiceCleanup") ?? "") ?? .off
        showsLive = defaults.bool(forKey: "showsLive")
        presentation = Self.presentation(defaults)
        showsCardSettings = defaults.object(forKey: "showsCardSettings") as? Bool ?? true
        drawerPlace = DrawerPlace(stored: defaults.string(forKey: "liveDrawerPlace"))
        drawerScreenID = defaults.string(forKey: "liveDrawerScreen")
        liveTextOff = defaults.bool(forKey: "liveTextOff")
        capturesLiveText = defaults.bool(forKey: "capturesLiveText")
        timing = TranscriptionTiming(rawValue: defaults.string(forKey: "timing") ?? "") ?? .immediately
        keepRecordings = KeepRecordings(rawValue: defaults.object(forKey: "keepRecordings") as? Int ?? 30) ?? .month
        questionTime = QuestionTime(rawValue: defaults.integer(forKey: "questionTime")) ?? .three
        microphoneID = defaults.string(forKey: "microphoneID")
        modelID = defaults.string(forKey: "modelID") ?? ModelCatalog.recommended.id
        introSeen = defaults.bool(forKey: "introSeen")
        introStarted = defaults.bool(forKey: "introStarted")
        // The Replace words rules of earlier versions become the glossary's first words.
        glossary = defaults.string(forKey: "glossary").map { Glossary(stored: $0) }
            ?? Glossary(replacing: defaults.string(forKey: "termReplacements") ?? "")
        fileName = FileNameTemplate(stored: defaults.string(forKey: "fileName"))
        pluginsEnabled = defaults.object(forKey: "pluginsEnabled") as? Bool ?? true
        asksToRecord = defaults.object(forKey: "asksToRecord") as? Bool ?? true
        unaskedApps = defaults.stringArray(forKey: "unaskedApps") ?? []
        typesByVoice = defaults.bool(forKey: "typesByVoice")
        typingKey = TypingKey(rawValue: defaults.string(forKey: "typingKey") ?? "") ?? .rightOption
        typingLanguage = Languages.offered(defaults.string(forKey: "typingLanguage") ?? SpokenLanguage.auto)
        recordShortcut = Shortcut(stored: defaults.string(forKey: "recordShortcut")) ?? .record
        showsInDock = Self.showsInDock(defaults)
        summaryPluginID = defaults.string(forKey: "summaryPluginID").flatMap(UUID.init(uuidString:))
        transcriptFolderID = defaults.string(forKey: "transcriptFolderID").flatMap(UUID.init(uuidString:))
        summaryFolderID = defaults.string(forKey: "summaryFolderID").flatMap(UUID.init(uuidString:))
        lastRecording = LastRecording(id: defaults.string(forKey: "lastRecording").flatMap(UUID.init(uuidString:)))
        summaryAuto = SummaryAuto(rawValue: defaults.string(forKey: "summaryAuto") ?? "") ?? .manual
        summaryWait = SummaryWait(rawValue: defaults.string(forKey: "summaryWait") ?? "") ?? .titleAndNames
        applyLanguage()
        // The language picked at first launch, from the Mac's, is the one the system menus use next time too.
        defaults.set([appLanguage.rawValue], forKey: "AppleLanguages")
    }

    private func applyLanguage() {
        defaults.set(appLanguage.rawValue, forKey: "appLanguage")
        Localization.shared.language = appLanguage
        MenuLanguage.shared.apply(appLanguage)
        onLanguageChange?(appLanguage)
    }

    /// Readable before there are settings: the Dock icon is decided while Tact is still launching.
    static func showsInDock(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showsInDockKey) as? Bool ?? true
    }

    /// Before each meeting had its own this was Presentation Mode's one switch, which they start with.
    static func presentation(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: presentationKey)
    }

    /// Set app-wide so every window and the menu bar panel switch at once; nil follows the system.
    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// Whether the mic uses voice processing for a meeting in this mode. Never in Automatic: it may turn
    /// out to be online, where this makes the others quieter and garbles their echo.
    func usesVoiceCleanup(for mode: MeetingMode) -> Bool {
        switch (voiceCleanup, mode) {
        case (.off, _), (_, .online), (_, .auto): false
        case (.hybrid, .hybrid), (.inPersonAndHybrid, _): true
        case (.hybrid, _): false
        }
    }
}

enum Languages {
    /// The language's own name: "한국어", "English".
    static func name(_ code: String) -> String {
        Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized(with: Locale(identifier: code)) ?? code
    }

    /// The language as the app's own language calls it: "Korean" in the English UI, "한국어" in the Korean
    /// one. For lists, headers and a pop-up's value; the menu that picks a language has `choice`.
    @MainActor static func shown(_ code: String) -> String {
        guard code != SpokenLanguage.auto else {
            return tr("Automatic", "자동")
        }
        let app = Locale(identifier: AppLanguage.current.rawValue)
        return app.localizedString(forLanguageCode: code)?.capitalized(with: app) ?? code
    }

    /// In the menu that picks a language: its own name, so it is found in either UI.
    @MainActor static func choice(_ code: String) -> String {
        code == SpokenLanguage.auto ? shown(code) : name(code)
    }

    /// What can be picked for a meeting.
    static let supported = [SpokenLanguage.auto] + SpokenLanguage.all

    /// A meeting saved in a language that is no longer offered uses the first one that is.
    static func offered(_ code: String) -> String {
        supported.contains(code) ? code : SpokenLanguage.all[0]
    }

    /// The language's own name in an example of a file name. A real file never says "Automatic".
    @MainActor static func example(_ code: String) -> String {
        name(code == SpokenLanguage.auto ? AppLanguage.current.rawValue : offered(code))
    }
}
