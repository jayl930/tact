import AppKit
import Foundation
import Observation
import TactCore

/// User preferences, stored in UserDefaults. Lists that belong to the library (folders, people) live in SQLite.
@MainActor
@Observable
final class AppSettings {
    enum Appearance: String, CaseIterable {
        case system, light, dark

        var title: String { rawValue.capitalized }
    }

    enum VoiceCleanup: String, CaseIterable {
        case off
        case hybrid
        case inPersonAndHybrid

        var title: String {
            switch self {
            case .off: "Off"
            case .hybrid: "Hybrid"
            case .inPersonAndHybrid: "In person & hybrid"
            }
        }
    }

    enum KeepRecordings: Int, CaseIterable {
        case week = 7
        case month = 30
        case forever = 0

        var title: String {
            switch self {
            case .week: "7 days"
            case .month: "30 days"
            case .forever: "Forever"
            }
        }

        var days: Int? { self == .forever ? nil : rawValue }
    }

    private let defaults: UserDefaults

    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            applyAppearance()
        }
    }
    var voiceCleanup: VoiceCleanup { didSet { defaults.set(voiceCleanup.rawValue, forKey: "voiceCleanup") } }
    var timing: TranscriptionTiming { didSet { defaults.set(timing.rawValue, forKey: "timing") } }
    var keepRecordings: KeepRecordings { didSet { defaults.set(keepRecordings.rawValue, forKey: "keepRecordings") } }
    var languages: [String] { didSet { defaults.set(languages, forKey: "languages") } }
    var modelID: String {
        didSet {
            defaults.set(modelID, forKey: "modelID")
            onModelChange?()
        }
    }
    /// Lets recordings that waited for a model start once one is picked.
    @ObservationIgnored var onModelChange: (() -> Void)?
    /// One rule per line, `엘엘엠 → LLM`. See `TermReplacements`.
    var termReplacements: String { didSet { defaults.set(termReplacements, forKey: "termReplacements") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        voiceCleanup = VoiceCleanup(rawValue: defaults.string(forKey: "voiceCleanup") ?? "") ?? .hybrid
        timing = TranscriptionTiming(rawValue: defaults.string(forKey: "timing") ?? "") ?? .immediately
        keepRecordings = KeepRecordings(rawValue: defaults.object(forKey: "keepRecordings") as? Int ?? 30) ?? .month
        languages = defaults.stringArray(forKey: "languages") ?? ["ko", "en"]
        modelID = defaults.string(forKey: "modelID") ?? ModelCatalog.recommended.id
        termReplacements = defaults.string(forKey: "termReplacements") ?? ""
    }

    /// Set app-wide so every window and the menu bar panel switch at once; nil follows the system.
    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// Whether the mic uses voice processing for a meeting in this mode.
    func usesVoiceCleanup(for mode: MeetingMode) -> Bool {
        switch (voiceCleanup, mode) {
        case (.off, _), (_, .online): false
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

    /// Languages Cohere Transcribe 2 supports.
    static let supported = ["ko", "en", "ja", "zh", "de", "fr", "es", "it", "pt", "nl", "pl", "el", "ar", "vi"]
}
