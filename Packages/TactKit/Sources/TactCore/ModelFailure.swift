/// Why a model asked over its API, or one on this Mac through Ollama, gave no summary.
public enum ModelFailure: Equatable, Sendable {
    /// No model is chosen yet.
    case noModel
    /// The service or Ollama doesn't have that model.
    case modelMissing
    /// The answer hit its length limit. Half a summary reads like a whole one, so it is never kept.
    case cutOff
    /// The transcript is longer than the model takes.
    case tooLong
    /// The model, or the service's filter, refused to write it.
    case declined
    /// Too many requests, or the service is overloaded: it may work in a moment.
    case busy
    /// The account behind the key has no credit left.
    case noCredit
    /// How long Tact waited.
    case timedOut(seconds: Int)
    /// The address of the user's own server is their Ollama's. Asked like other servers, Ollama cuts a long
    /// meeting without a word, and may run the model in its cloud: its own plugin sees to both.
    case ollamaServer
    /// Nothing answers on 127.0.0.1:11434.
    case ollamaNotRunning
    /// Ollama's version. Tact needs 0.12.6 or newer.
    case ollamaOutdated(String)
}
