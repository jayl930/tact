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
    /// Told each step as it starts; nil when there is no step to name.
    public var progress: @Sendable (SummaryStep?) -> Void
    /// Off while Tact records or transcribes: a model on this Mac would slow that down, so it stops and waits.
    public var macIsFree: LiveFlag

    public init(isTest: Bool = false, progress: @escaping @Sendable (SummaryStep?) -> Void = { _ in },
                macIsFree: LiveFlag = LiveFlag(true)) {
        self.isTest = isTest
        self.progress = progress
        self.macIsFree = macIsFree
    }

    public static let test = SummaryRun(isTest: true)
}
