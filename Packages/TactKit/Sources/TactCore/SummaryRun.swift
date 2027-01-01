import Foundation

/// What a summary that takes several steps is doing, for the user who waits for it.
public enum SummaryStep: Sendable, Equatable {
    /// The Mac is recording or transcribing, or another summary is being written on it.
    case waiting
    /// Taking notes of one part of the meeting, counted from 1.
    case notes(Int, total: Int)
    case outline
    /// Writing one section, counted from 1.
    case writing(Int, total: Int)
    case opening
}

/// How a plugin is asked for one summary, and what it tells and asks Tact meanwhile.
public struct SummaryRun: Sendable {
    /// With the made-up meeting: it gets less time and waits for nothing.
    public var isTest: Bool
    /// A rule asked for it, so nobody sits in front of it: without a connection it waits for one. Asked by hand it
    /// says at once that there is none.
    public var waitsForNetwork: Bool
    /// Told each step as it starts; nil when there is no step to name.
    public var progress: @Sendable (SummaryStep?) -> Void
    /// False while Tact records or transcribes: a model on this Mac would slow that down.
    public var macIsFree: @Sendable () async -> Bool

    public init(isTest: Bool = false, waitsForNetwork: Bool = false, progress: @escaping @Sendable (SummaryStep?) -> Void = { _ in },
                macIsFree: @escaping @Sendable () async -> Bool = { true }) {
        self.isTest = isTest
        self.waitsForNetwork = waitsForNetwork
        self.progress = progress
        self.macIsFree = macIsFree
    }

    public static let test = SummaryRun(isTest: true)
}
