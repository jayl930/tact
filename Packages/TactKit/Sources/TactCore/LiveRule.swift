/// When live text is made. It is made in the background from a recording's first second, even while nobody
/// looks, so that opening it in the middle of a meeting shows what was said. That is only done where it
/// costs next to nothing; anywhere else it is made for whoever switched it on.
public struct LiveRule: Equatable, Sendable {
    /// Switched off altogether, by the hidden setting.
    public var isOff: Bool
    /// The switch of the meeting being recorded.
    public var isShown: Bool
    /// The model's heavy part runs on the Neural Engine, not on the GPU.
    public var usesNeuralEngine: Bool
    /// The Mac is in Low Power Mode.
    public var savesPower: Bool

    public init(isOff: Bool, isShown: Bool, usesNeuralEngine: Bool, savesPower: Bool) {
        self.isOff = isOff
        self.isShown = isShown
        self.usesNeuralEngine = usesNeuralEngine
        self.savesPower = savesPower
    }

    public var makesText: Bool {
        !isOff && (isShown || usesNeuralEngine && !savesPower)
    }
}
