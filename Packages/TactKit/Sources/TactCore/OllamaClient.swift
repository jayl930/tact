import Foundation
import os

/// Asks the user's own Ollama for a summary. It talks to this Mac and nowhere else, and never to a model
/// that Ollama would run in its cloud: a meeting summarized this way doesn't leave the Mac.
public enum OllamaClient {
    static let port = 11434
    static let server = "http://127.0.0.1:\(port)"
    /// The first Ollama that refuses a text that is too long when asked to, instead of cutting it without a word.
    static let oldestVersion = "0.12.6"
    /// How long a model may take to get to the first of an answer: it is loaded and reads the whole prompt by then, and
    /// Ollama says nothing of either, so it bounds one that hangs. From then on that is `AnswerStream.longestPause`, and a
    /// model that goes on writing has no limit, however slow the Mac.
    static let summaryTimeout: TimeInterval = 900
    static let testTimeout: TimeInterval = 180
    /// For a question Ollama answers without a model.
    static let questionTimeout: TimeInterval = 30
    /// The room a summary gets in tokens, transcript and answer together; one pass over a long meeting gets more.
    static let standardContext = 16_384
    static let contextStep = 8_192
    /// How long the minutes of one pass may get.
    static let answerTokens = 4_000

    /// The models on this Mac that can write, by name. Never ones that run in Ollama's cloud.
    public static func models() async -> Result<[ModelChoice], PluginFailure> {
        await OllamaServer().models()
    }

    /// Whether an Ollama answers, also one that is too old: that is told when it is asked for a summary.
    static func isRunning(_ server: OllamaServer = OllamaServer()) async -> Bool {
        switch await server.problem() {
        case nil, .model(.ollamaOutdated)?: true
        default: false
        }
    }

    /// Writes the summary with the user's model: a long meeting in parts, any other in one pass. One
    /// summary at a time, and only while the Mac has nothing to record or transcribe: it gives way to that at once.
    public static func summarize(_ connection: OllamaConnection, values: [PluginValue: String],
                                 run: SummaryRun) async -> Result<String, PluginFailure> {
        await OllamaSummary(connection: connection, values: values, run: run).make()
    }

    // MARK: - Requests

    /// What stays the same in every request of one summary. Another `context` would make Ollama load the
    /// model again.
    struct Chat: Sendable {
        var model: String
        var context: Int
        /// It can think before it answers, which is switched off: that takes long and uses up the answer's room.
        var thinks: Bool
        var isTest: Bool
    }

    /// A question to Ollama itself, or with a body something for it to do.
    static func request(_ path: String, body: [String: Any]? = nil,
                        timeout: TimeInterval = questionTimeout) -> Result<URLRequest, PluginFailure> {
        guard let url = URL(string: server + path) else {
            return .failure(.invalidAddress)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        if let body {
            guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else {
                return .failure(.invalidBody)
            }
            request.httpMethod = "POST"
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return .success(request)
    }

    static func chatRequest(_ chat: Chat, _ prompt: ModelPrompt) -> Result<URLRequest, PluginFailure> {
        var messages = [["role": "user", "content": prompt.user]]
        if !prompt.system.isEmpty {
            messages.insert(["role": "system", "content": prompt.system], at: 0)
        }
        let options: [String: Any] = ["num_ctx": chat.context, "num_predict": prompt.maxTokens, "temperature": 0.2]
        var body: [String: Any] = [
            "model": chat.model,
            "messages": messages,
            "stream": true,
            // Too long is an error, not a summary of what was left of the meeting.
            "truncate": false,
            "shift": false,
            // Long enough from one question of a summary to the next, and not for long once Tact has quit in between.
            "keep_alive": "5m",
            "options": options,
        ]
        if chat.thinks {
            body["think"] = false
        }
        return request("/api/chat", body: body, timeout: chat.isTest ? testTimeout : summaryTimeout)
    }

    /// Frees the memory a model takes, instead of holding it for the rest of its five minutes.
    static func unloadRequest(_ model: String) -> Result<URLRequest, PluginFailure> {
        request("/api/generate", body: ["model": model, "keep_alive": 0])
    }

    /// The request for minutes in one pass: the standard one, what the user asks for besides, and the meeting.
    static func prompt(_ connection: OllamaConnection, values: [PluginValue: String]) -> ModelPrompt {
        var system = PluginTemplate.fill(SummaryPrompt.instructions, with: values)
        let extra = connection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            system += "\n\nThe user's own requests for these minutes. Follow them, also where they differ from the above:\n" + extra
        }
        let language = values[.language]?.lowercased() ?? ""
        let isKorean = language.contains("한국어") || language.contains("korean")
        let user = PluginTemplate.fill(SummaryPrompt.meeting(isKorean ? .korean : .english), with: values)
        return ModelPrompt(system: system, user: user, maxTokens: answerTokens)
    }

    /// The tokens one pass needs room for, in steps, so meetings of about the same length share a loaded
    /// model. Nil when it doesn't fit in the most the model takes.
    static func context(for prompt: ModelPrompt, limit: Int?) -> Int? {
        let needed = LongSummary.tokens(prompt.system) + LongSummary.tokens(prompt.user) + prompt.maxTokens
        let limit = limit ?? .max
        guard needed <= limit else {
            return nil
        }
        let rounded = (needed + contextStep - 1) / contextStep * contextStep
        return min(max(rounded, standardContext), limit)
    }

    // MARK: - Reading answers

    /// What Ollama says about one model.
    struct Model: Equatable, Sendable {
        /// The most tokens it takes; nil when Ollama doesn't say.
        var context: Int?
        var thinks: Bool
    }

    /// Why the Ollama that gave this answer can't be used; nil when it can.
    static func versionFailure(status: Int, answer: Data) -> PluginFailure? {
        guard (200..<300).contains(status), let version = json(answer)["version"] as? String else {
            // Another program has its port.
            return .model(.ollamaNotRunning)
        }
        return isCurrent(version) ? nil : .model(.ollamaOutdated(version))
    }

    /// Whether a version is `oldestVersion` or newer, number by number: "0.12.10" is newer than "0.12.6".
    static func isCurrent(_ version: String) -> Bool {
        let (found, oldest) = (numbers(version), numbers(oldestVersion))
        for index in 0..<max(found.count, oldest.count) {
            let have = index < found.count ? found[index] : 0
            let need = index < oldest.count ? oldest[index] : 0
            if have != need {
                return have > need
            }
        }
        return true
    }

    /// "0.12.6-rc1" as 0, 12, 6.
    private static func numbers(_ version: String) -> [Int] {
        version.prefix { $0 != "-" && $0 != "+" }.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func models(status: Int, answer: Data) -> Result<[ModelChoice], PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, answer: answer))
        }
        guard let list = json(answer)["models"] as? [[String: Any]] else {
            return .failure(.noSummary(PluginClient.start(of: answer)))
        }
        let models = list.compactMap { item -> ModelChoice? in
            guard let id = item["model"] as? String ?? item["name"] as? String, !id.isEmpty, !isRemote(item) else {
                return nil
            }
            // One that only finds similar texts can't write.
            if let abilities = item["capabilities"] as? [String], !abilities.contains("completion") {
                return nil
            }
            return ModelChoice(id: id, name: item["name"] as? String ?? id)
        }
        return .success(models.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }

    static func model(status: Int, answer: Data) -> Result<Model, PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, answer: answer))
        }
        let said = json(answer)
        guard !isRemote(said) else {
            return .failure(.model(.modelMissing))
        }
        let info = said["model_info"] as? [String: Any] ?? [:]
        let architecture = info["general.architecture"] as? String ?? ""
        let context = (info["\(architecture).context_length"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let abilities = said["capabilities"] as? [String] ?? []
        return .success(Model(context: context, thinks: abilities.contains("thinking")))
    }

    /// Whether a model only has its name on this Mac and runs in Ollama's cloud.
    private static func isRemote(_ model: [String: Any]) -> Bool {
        ["remote_host", "remote_model"].contains { (model[$0] as? String)?.isEmpty == false }
    }

    /// What a chat's answer means: the text the model wrote, or why there is none. Every line has the next bit of it, and
    /// the last one says how it ended.
    static func summary(status: Int, answer: Data) -> Result<String, PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, answer: answer))
        }
        var content = ""
        var ending = ""
        for line in answer.split(separator: UInt8(ascii: "\n")) {
            let said = json(line)
            guard !(said["error"] is String) else {
                // It had begun to answer, or it would have said this with a status.
                return .failure(failure(status: 500, answer: line))
            }
            content += written(in: said)
            ending = said["done_reason"] as? String ?? ending
        }
        let text = ModelClient.withoutThinking(content).trimmingCharacters(in: .whitespacesAndNewlines)
        switch ending {
        case "stop" where !text.isEmpty: return .success(text)
        case "stop",
             "" where text.isEmpty: return .failure(.noSummary(PluginClient.start(of: answer)))
        case "length": return .failure(.model(.cutOff))
        default: return .failure(.interrupted(ending))
        }
    }

    /// What one line of an answer says of how far the model is. The last one is marked as done, or has an error.
    static func line(_ line: Data) -> AnswerLine {
        let said = json(line)
        if said["done"] as? Bool == true || said["error"] is String {
            return .end
        }
        if !written(in: said).isEmpty {
            return .text
        }
        let thought = (said["message"] as? [String: Any])?["thinking"] as? String ?? ""
        return thought.isEmpty ? .nothing : .thought
    }

    private static func written(in line: [String: Any]) -> String {
        (line["message"] as? [String: Any])?["content"] as? String ?? ""
    }

    /// Why an answer that isn't a success has nothing in it. Ollama says it as {"error": "..."}.
    static func failure(status: Int, answer: Data) -> PluginFailure {
        let message = json(answer)["error"] as? String ?? PluginClient.start(of: answer)
        let words = message.lowercased()
        let isTooLong = words.contains("context") || words.contains("too long") || words.contains("exceeds")
        switch status {
        case 300..<400: return .redirected
        case 400 where isTooLong: return .model(.tooLong)
        case 404: return .model(.modelMissing)
        case 503: return .model(.busy)
        default: return .status(status, message)
        }
    }

    private static func json(_ answer: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] ?? [:]
    }
}

/// Ollama on this Mac. Tests put their own `fetch` in its place.
struct OllamaServer: Sendable {
    typealias Fetch = @Sendable (URLRequest) async -> Result<(status: Int, data: Data), PluginFailure>

    /// An answer to a question without a model has nothing in it that one writes, so it has to come within the request's limit.
    var fetch: Fetch = { await PluginClient.stream($0) { OllamaClient.line($0) } }

    func ask(_ request: Result<URLRequest, PluginFailure>) async -> Result<(status: Int, data: Data), PluginFailure> {
        let ready: URLRequest
        switch request {
        case .success(let made): ready = made
        case .failure(let failure): return .failure(failure)
        }
        return await fetch(ready).mapError { failure in
            // No network is needed to reach this Mac: Ollama isn't there, or quit while it was asked.
            if case .network = failure {
                return .model(.ollamaNotRunning)
            }
            return ModelClient.timed(failure, after: ready.timeoutInterval)
        }
    }

    /// Why Ollama can't be used; nil when it runs and is new enough.
    func problem() async -> PluginFailure? {
        switch await ask(OllamaClient.request("/api/version")) {
        case .success(let answer): return OllamaClient.versionFailure(status: answer.status, answer: answer.data)
        case .failure(let failure): return failure
        }
    }

    func models() async -> Result<[ModelChoice], PluginFailure> {
        if let problem = await problem() {
            return .failure(problem)
        }
        return await ask(OllamaClient.request("/api/tags")).flatMap { OllamaClient.models(status: $0.status, answer: $0.data) }
    }

    func model(_ name: String) async -> Result<OllamaClient.Model, PluginFailure> {
        await ask(OllamaClient.request("/api/show", body: ["model": name])).flatMap {
            OllamaClient.model(status: $0.status, answer: $0.data)
        }
    }
}

/// One summary by Ollama, from waiting for its turn to freeing the model's memory.
struct OllamaSummary: Sendable {
    private struct State: Sendable {
        /// The step the summary is at, to name again after a wait.
        var step: SummaryStep?
        var asked: Set<OllamaQuestion> = []
        var last: OllamaQuestion?
        /// Whether the last thing asked got no answer.
        var failed = false
    }

    /// What a cancelled summary ends with. Nobody sees it.
    private static let stopped = Result<String, PluginFailure>.failure(.network(""))

    let connection: OllamaConnection
    let values: [PluginValue: String]
    let run: SummaryRun
    var server = OllamaServer()
    var turns = CLITurns.ollama
    var memory = OllamaMemory.shared
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(connection: OllamaConnection, values: [PluginValue: String], run: SummaryRun) {
        self.connection = connection
        self.values = values
        self.run = run
    }

    func make() async -> Result<String, PluginFailure> {
        guard !connection.model.isEmpty else {
            return .failure(.model(.noModel))
        }
        guard !run.isTest else {
            return await write()
        }
        if await turns.isBusy {
            run.progress(.waiting)
        }
        guard await turns.takeUnlessCancelled() else {
            return Self.stopped
        }
        run.progress(nil)
        let result = await write()
        // Asked and handed over at once: one that leaves the line in between would leave the model loaded.
        if await !turns.giveToNext() {
            await freeMemory()
            await turns.give()
        }
        return result
    }

    private func write() async -> Result<String, PluginFailure> {
        guard await macIsReady() else {
            return Self.stopped
        }
        if let problem = await server.problem() {
            return .failure(problem)
        }
        switch await server.model(connection.model) {
        case .success(let model):
            if connection.splits, !run.isTest, LongSummary.isLong(values) {
                return await writeInParts(model)
            }
            return await writeInOnePass(model)
        case .failure(let failure):
            return .failure(failure)
        }
    }

    private func writeInOnePass(_ model: OllamaClient.Model) async -> Result<String, PluginFailure> {
        let prompt = OllamaClient.prompt(connection, values: values)
        guard let context = OllamaClient.context(for: prompt, limit: model.context) else {
            return .failure(.model(.tooLong))
        }
        return await ask(prompt, chat(model, context: context))
    }

    private func writeInParts(_ model: OllamaClient.Model) async -> Result<String, PluginFailure> {
        let context = min(OllamaClient.standardContext, model.context ?? OllamaClient.standardContext)
        let chat = chat(model, context: context)
        let result = await LongSummary.make(values, extra: connection.text, context: context, progress: { step in
            state.withLock { $0.step = step }
            run.progress(step)
        }, ask: { prompt in
            await askOrRemember(prompt, chat)
        })
        let end = state.withLock { $0 }
        switch result {
        case .success:
            await memory.forget(end.asked)
        case .failure:
            // The answers so far are kept for the next try, but not one that was no use: it would fail again.
            if !end.failed, !Task.isCancelled, let last = end.last {
                await memory.forget([last])
            }
        }
        return result
    }

    private func chat(_ model: OllamaClient.Model, context: Int) -> OllamaClient.Chat {
        OllamaClient.Chat(model: connection.model, context: context, thinks: model.thinks, isTest: run.isTest)
    }

    /// The answer an earlier try got to the same question, or a new one. Asked twice in one summary, the
    /// first answer was no use, so it is asked for again.
    private func askOrRemember(_ prompt: ModelPrompt, _ chat: OllamaClient.Chat) async -> Result<String, PluginFailure> {
        let question = OllamaQuestion(model: chat.model, context: chat.context, prompt: prompt)
        let isFirst = state.withLock { state in
            state.last = question
            return state.asked.insert(question).inserted
        }
        if isFirst, !Task.isCancelled, let kept = await memory.answer(to: question) {
            state.withLock { $0.failed = false }
            return .success(kept)
        }
        let answer = await ask(prompt, chat)
        switch answer {
        case .success(let text):
            state.withLock { $0.failed = false }
            await memory.keep(text, for: question)
        case .failure:
            state.withLock { $0.failed = true }
        }
        return answer
    }

    /// Asks for as long as it takes to get an answer while the Mac is free: a question that a recording or a transcription
    /// breaks off is asked again after it.
    private func ask(_ prompt: ModelPrompt, _ chat: OllamaClient.Chat) async -> Result<String, PluginFailure> {
        while await macIsReady() {
            if !run.isTest {
                let tokens = LongSummary.tokens(prompt.system) + LongSummary.tokens(prompt.user) + prompt.maxTokens
                if await memory.isFull(chat.model, asking: tokens, room: chat.context) {
                    _ = await server.ask(OllamaClient.unloadRequest(chat.model))
                }
            }
            if let answer = await answerWhileFree(prompt, chat) {
                return answer
            }
        }
        return Self.stopped
    }

    /// The answer to one question; nil when the Mac got something to record or transcribe before it came, or the summary
    /// was cancelled. The request is over by then.
    private func answerWhileFree(_ prompt: ModelPrompt, _ chat: OllamaClient.Chat) async -> Result<String, PluginFailure>? {
        guard !run.isTest else {
            return await answer(prompt, chat)
        }
        return await withTaskGroup(of: Result<String, PluginFailure>?.self) { group in
            group.addTask { await answer(prompt, chat) }
            group.addTask {
                await run.macIsFree.wait(for: false)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            if let first {
                return first
            }
            // An answer that was whole by then is as good as any.
            guard let last = await group.next(), case .success(let text)? = last else {
                return nil
            }
            return .success(text)
        }
    }

    private func answer(_ prompt: ModelPrompt, _ chat: OllamaClient.Chat) async -> Result<String, PluginFailure> {
        await server.ask(OllamaClient.chatRequest(chat, prompt)).flatMap {
            OllamaClient.summary(status: $0.status, answer: $0.data)
        }
    }

    /// Waits while Tact records or transcribes, which matters more than a summary. False when the summary
    /// was cancelled.
    private func macIsReady() async -> Bool {
        guard !run.isTest else {
            return true
        }
        guard !Task.isCancelled, !run.macIsFree.isOn else {
            return !Task.isCancelled
        }
        run.progress(.waiting)
        // The recording or the transcription needs it, for as long as it takes.
        await freeMemory()
        // It can be busy again by the time this summary gets its turn to go on.
        while !Task.isCancelled, !run.macIsFree.isOn {
            await run.macIsFree.wait(for: true)
        }
        guard !Task.isCancelled else {
            return false
        }
        run.progress(state.withLock { $0.step })
        return true
    }

    /// In a task of its own: a cancelled summary frees the memory too.
    private func freeMemory() async {
        let models = await memory.takeLoaded()
        let server = server
        await Task {
            for model in models {
                _ = await server.ask(OllamaClient.unloadRequest(model))
            }
        }.value
    }
}

/// One request of a summary in parts. The same question to the same model has the same answer.
struct OllamaQuestion: Hashable, Sendable {
    let model: String
    let context: Int
    let prompt: ModelPrompt
}

/// What Tact remembers between summaries by Ollama, until it quits and never on disk: the answers of
/// one that didn't get to its end, so the next try goes on from there, and the models it had loaded.
actor OllamaMemory {
    static let shared = OllamaMemory()
    static let limit = 200

    private var answers: [OllamaQuestion: String] = [:]
    /// The questions answered, oldest first.
    private var order: [OllamaQuestion] = []
    /// The models Tact had loaded, and the tokens it asked each since.
    private var loaded: [String: Int] = [:]

    func answer(to question: OllamaQuestion) -> String? {
        answers[question]
    }

    func keep(_ answer: String, for question: OllamaQuestion) {
        if answers.updateValue(answer, forKey: question) == nil {
            order.append(question)
        }
        if order.count > Self.limit {
            answers[order.removeFirst()] = nil
        }
    }

    func forget(_ questions: Set<OllamaQuestion>) {
        order.removeAll { questions.contains($0) }
        for question in questions {
            answers[question] = nil
        }
    }

    /// Notes a question to a model, and tells whether to free the model first. Ollama keeps what it read
    /// for every question until then, which took 15 GB by the end of a long meeting and 8 at its start.
    /// Loading again takes seconds, so nothing more is kept than one question may take.
    func isFull(_ model: String, asking tokens: Int, room: Int) -> Bool {
        let held = loaded[model] ?? 0
        let isFull = held > 0 && held + tokens > room
        loaded[model] = isFull ? tokens : held + tokens
        return isFull
    }

    /// The models to free, each named once.
    func takeLoaded() -> Set<String> {
        defer { loaded = [:] }
        return Set(loaded.keys)
    }
}
