import Foundation
import TactEngineKit

/// When Tact asks a plugin for a summary without being told to.
public enum SummaryAuto: String, Codable, Sendable, CaseIterable {
    /// Never: only the button asks.
    case manual
    /// Once the recording has what `SummaryWait` names.
    case whenReady
    /// As soon as the transcript is there.
    case immediately

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .manual: language.pick("Manually", "직접")
        case .whenReady: language.pick("When ready", "준비되면")
        case .immediately: language.pick("Right away", "바로")
        }
    }
}

/// What "when ready" waits for. A summary of "Speaker 2 said" under a made-up title is money spent on
/// something that has to be made again.
public enum SummaryWait: String, Codable, Sendable, CaseIterable {
    case titleAndNames
    case names
    case title

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .titleAndNames: language.pick("Title and attendees’ names", "제목과 참석자 이름")
        case .names: language.pick("Attendees’ names only", "참석자 이름만")
        case .title: language.pick("Title only", "제목만")
        }
    }

    var needsTitle: Bool { self != .names }
    var needsNames: Bool { self != .title }
}

/// Where a summary's file goes.
public enum SummaryPlace: Codable, Sendable, Hashable {
    /// Where Settings says.
    case standard
    /// The folder its transcript is in.
    case besideTranscript
    case folder(Folder.ID)

    /// Kept as one word: "standard", "beside", or the folder's id.
    public init(from decoder: any Decoder) throws {
        let stored = try decoder.singleValueContainer().decode(String.self)
        switch stored {
        case "beside": self = .besideTranscript
        default: self = UUID(uuidString: stored).map(SummaryPlace.folder) ?? .standard
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .standard: try container.encode("standard")
        case .besideTranscript: try container.encode("beside")
        case .folder(let id): try container.encode(id.uuidString)
        }
    }
}

/// How summaries are made for one meeting's recordings, or for recordings without a meeting.
public struct SummaryRule: Codable, Sendable, Hashable {
    public var auto: SummaryAuto
    public var wait: SummaryWait
    /// Nil is the plugin from Settings.
    public var pluginID: Plugin.ID?
    public var place: SummaryPlace

    public init(auto: SummaryAuto = .manual, wait: SummaryWait = .titleAndNames, pluginID: Plugin.ID? = nil,
                place: SummaryPlace = .standard) {
        self.auto = auto
        self.wait = wait
        self.pluginID = pluginID
        self.place = place
    }

    private enum CodingKeys: String, CodingKey {
        case auto, wait, pluginID, place
    }

    /// A rule saved by another version of Tact still reads: what it doesn't say is the standard.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        auto = (try? container.decodeIfPresent(SummaryAuto.self, forKey: .auto)) ?? .manual
        wait = (try? container.decodeIfPresent(SummaryWait.self, forKey: .wait)) ?? .titleAndNames
        pluginID = try? container.decodeIfPresent(UUID.self, forKey: .pluginID)
        place = (try? container.decodeIfPresent(SummaryPlace.self, forKey: .place)) ?? .standard
    }
}

/// Something "when ready" still waits for.
public enum SummaryNeed: Hashable, Sendable {
    /// It is still called what Tact called it.
    case title
    /// How many speakers have no name yet.
    case names(Int)

    /// What a recording lacks of what `wait` names. `names` holds the people there are: a speaker whose
    /// person was deleted has no name again.
    public static func needs(of recording: Recording, wait: SummaryWait, names: [UUID: String]) -> [SummaryNeed] {
        var needs: [SummaryNeed] = []
        if wait.needsTitle, AppLanguage.isUntitledMeeting(recording.title) {
            needs.append(.title)
        }
        if wait.needsNames {
            let unnamed = recording.result?.speakers.filter { $0.personID.flatMap { names[$0] } == nil }.count ?? 0
            if unnamed > 0 {
                needs.append(.names(unnamed))
            }
        }
        return needs
    }
}
