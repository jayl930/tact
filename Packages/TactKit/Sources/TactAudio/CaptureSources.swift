/// The microphone as a recording uses it: `MicCapture`, or a made-up one in tests.
protocol MicSource: AnyObject, Sendable {
    var onChunk: (@Sendable (AudioChunk) -> Void)? { get set }

    /// Whether macOS lets Tact use it. Asks the person the first time.
    func isAllowed() async -> Bool
    func start(voiceProcessing: Bool, microphoneID: String?) throws
    func restart() throws
    func stop()
    func isUsingDefaultInstead() -> Bool
}

/// What the Mac plays as a recording uses it: `SystemAudioCapture`, or a made-up one in tests.
protocol SystemSource: AnyObject, Sendable {
    var onChunk: (@Sendable (AudioChunk) -> Void)? { get set }
    var onStop: (@Sendable (_ byUser: Bool) -> Void)? { get set }

    func start() async throws
    func stop() async
}

extension MicCapture: MicSource {
    func isAllowed() async -> Bool { await Self.requestAccess() }
}

extension SystemAudioCapture: SystemSource {}
