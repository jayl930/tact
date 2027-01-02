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

    /// Nil when there is nothing in `answer` that either format has.
    init?(_ answer: Data, from service: ModelService) {
        if take(answer, from: service) {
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
            let isJSON = take(piece, from: service)
            if !isJSON, ending.isEmpty, Self.isEnd(piece) {
                // For some servers the only word on the end.
                ending = "stop"
            }
        }
    }

    /// What the lines that hold something hold. The others name an event, end one, or only keep the connection open.
    private static func pieces(in answer: Data) -> [Data] {
        let mark = Data("data:".utf8)
        return answer.split(separator: UInt8(ascii: "\n")).filter { $0.starts(with: mark) }.map { Data($0.dropFirst(mark.count)) }
    }

    /// The last thing that comes in OpenAI's format.
    private static func isEnd(_ piece: Data) -> Bool {
        String(bytes: piece, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]"
    }

    /// Adds what an answer, or a piece of one, says. False when it isn't JSON.
    private mutating func take(_ said: Data, from service: ModelService) -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: said)) as? [String: Any] else {
            return false
        }
        let choice = (json["choices"] as? [[String: Any]])?.first
        // OpenRouter can put it in either place.
        if error == nil, let wrong = json["error"] as? [String: Any] ?? choice?["error"] as? [String: Any], !wrong.isEmpty {
            error = ServiceError(wrong, otherwise: PluginClient.start(of: said))
        }
        if service == .claude {
            takeClaudes(json)
        } else if let choice {
            takeChats(choice)
        }
        return true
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
