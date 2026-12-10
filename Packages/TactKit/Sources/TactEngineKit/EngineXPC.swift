import Foundation

public enum EngineService {
    /// Bundle identifier of the XPC helper embedded in Tact.app/Contents/XPCServices.
    public static let name = "Kryptic.Tact.Engine"
}

/// What the helper exports. Jobs travel as JSON-encoded `EngineJob` / `EngineResult`.
@objc public protocol EngineServiceProtocol {
    func run(_ job: Data, reply: @escaping @Sendable (Data?, String?) -> Void)
    func cancel(jobID: String)
}

/// What the app exports back to the helper.
@objc public protocol EngineProgressReceiver: Sendable {
    func progress(jobID: String, stage: String, fraction: Double)
}

public enum EngineCoding {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
