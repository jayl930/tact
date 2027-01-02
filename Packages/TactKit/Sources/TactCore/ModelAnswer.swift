import Foundation

/// What a model wrote and how that ended, put together from an answer that came whole or piece by piece. Claude has
/// its own format (Messages); every other service has OpenAI's (Chat Completions). Piece by piece, both send lines of
/// server-sent events.
struct ModelAnswer {
    /// Only what was asked for: what a model thinks before comes apart from it.
    private(set) var text = ""
    /// The service's own word for how it ended; "" while it gave none.
    private(set) var ending = ""
    /// What went wrong, which can also come after a part of the text.
    private(set) var error: ServiceError?

    private init() {}

    /// Nil when there is nothing in `answer` that either format has.
    init?(_ answer: Data, from service: ModelService) {
        if let whole = Self.json(answer) {
            take(whole, from: service)
            if service == .custom, ending.isEmpty {
                // Some servers leave out how an answer ended. This one came whole.
                ending = "stop"
            }
            return
        }
        let pieces = Self.pieces(in: answer)
        guard !pieces.isEmpty else {
            return nil
        }
        for piece in pieces {
            if let json = Self.json(piece) {
                take(json, from: service)
            } else if service == .custom, ending.isEmpty, Self.isDone(piece) {
                // For some servers of the user's own the only word on the end. From a service that always says how an
                // answer ended it only means that nothing more comes.
                ending = "stop"
            }
        }
    }

    /// What one line of an answer that comes piece by piece says of how far the model is.
    static func line(_ line: Data, from service: ModelService) -> AnswerLine {
        guard let piece = pieces(in: line).first else {
            return .nothing
        }
        guard let json = json(piece) else {
            return service != .claude && isDone(piece) ? .end : .nothing
        }
        var said = ModelAnswer()
        said.take(json, from: service)
        // After an error nothing more comes, and some servers don't hang up then.
        if said.error != nil || service == .claude && json["type"] as? String == "message_stop" {
            return .end
        }
        if !said.text.isEmpty {
            return .text
        }
        let gotFurther = service == .claude ? isClaudesWork(json) : isChatsWork(json)
        return gotFurther ? .thought : .nothing
    }

    /// Claude names each event. While it thinks it sends pings, and the blocks of its thoughts with more or less in them.
    private static func isClaudesWork(_ json: [String: Any]) -> Bool {
        let type = json["type"] as? String ?? ""
        return type.hasPrefix("content_block") || type == "message_delta"
    }

    /// Every service has its own name for thoughts: "reasoning_content", "reasoning", "reasoning_details". So anything but
    /// the role counts, if there is something in it: an empty piece can be a sign of life. OpenAI and Gemini send nothing
    /// of their thoughts.
    private static func isChatsWork(_ json: [String: Any]) -> Bool {
        guard let choice = (json["choices"] as? [[String: Any]])?.first else {
            return false
        }
        if let ending = choice["finish_reason"] as? String, !ending.isEmpty {
            return true
        }
        let delta = choice["delta"] as? [String: Any] ?? [:]
        return delta.contains { name, value in
            guard name != "role" else {
                return false
            }
            if let text = value as? String {
                return !text.isEmpty
            }
            if let list = value as? [Any] {
                return !list.isEmpty
            }
            return false
        }
    }

    /// What the lines that hold something hold. The others name an event, end one, or only keep the connection open.
    private static func pieces(in answer: Data) -> [Data] {
        let mark = Data("data:".utf8)
        return answer.split(separator: UInt8(ascii: "\n")).filter { $0.starts(with: mark) }.map { Data($0.dropFirst(mark.count)) }
    }

    /// The last thing that comes in OpenAI's format.
    private static func isDone(_ piece: Data) -> Bool {
        String(bytes: piece, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]"
    }

    private static func json(_ said: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: said)) as? [String: Any]
    }

    /// What went wrong, as an object or, from some servers, only as words.
    private static func wrong(in json: [String: Any]) -> [String: Any]? {
        if let words = json["error"] as? String {
            return words.isEmpty ? nil : ["message": words]
        }
        let error = json["error"] as? [String: Any] ?? [:]
        return error.isEmpty ? nil : error
    }

    /// Adds what an answer, or a piece of one, says.
    private mutating func take(_ json: [String: Any], from service: ModelService) {
        let choice = (json["choices"] as? [[String: Any]])?.first
        // OpenRouter can put it in either place.
        let wrong = Self.wrong(in: json) ?? choice.flatMap { Self.wrong(in: $0) }
        if error == nil, let wrong {
            error = ServiceError(wrong, otherwise: Self.start(of: json))
        }
        if service == .claude {
            takeClaudes(json)
        } else if let choice {
            takeChats(choice)
        }
    }

    /// For an error without a message: all it came with.
    private static func start(of json: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
        return PluginClient.start(of: data ?? Data())
    }

    /// A whole message has its text in blocks, those with thoughts first. A piece has the next bit of one block, or how
    /// it all ended.
    private mutating func takeClaudes(_ json: [String: Any]) {
        let blocks = json["content"] as? [[String: Any]] ?? []
        for block in blocks where block["type"] as? String == "text" {
            text += block["text"] as? String ?? ""
        }
        let bit = json["delta"] as? [String: Any]
        if bit?["type"] as? String == "text_delta" {
            text += bit?["text"] as? String ?? ""
        }
        ending = json["stop_reason"] as? String ?? bit?["stop_reason"] as? String ?? ending
    }

    /// The content is a string, or parts with a text each.
    private mutating func takeChats(_ choice: [String: Any]) {
        let content = (choice["message"] as? [String: Any] ?? choice["delta"] as? [String: Any])?["content"]
        let parts = (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        text += content as? String ?? parts.joined()
        ending = choice["finish_reason"] as? String ?? ending
    }
}
