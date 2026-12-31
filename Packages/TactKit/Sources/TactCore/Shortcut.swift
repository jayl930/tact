/// The keys that record from any app: at least two modifiers with a letter, a number or a sign, so that
/// it is nothing typed by accident.
public struct Shortcut: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)

        /// In the order macOS writes them.
        fileprivate var signs: String {
            let all: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            return all.filter { contains($0.0) }.map { $0.1 }.joined()
        }
    }

    /// The key's place on the keyboard, which is what macOS listens for.
    public let keyCode: UInt16
    public let modifiers: Modifiers
    /// The sign on the key: "R".
    public let key: String

    /// ⌥⇧R, until another one is chosen.
    public static let record = Shortcut(15, [.option, .shift], "R")

    /// Nil for keys that can't be the shortcut.
    public init?(keyCode: UInt16, modifiers: Modifiers, key: String) {
        let key = key.uppercased()
        // Return, Esc, the arrows and the function keys stand for characters that are none of these.
        guard modifiers.signs.count >= 2, key.count == 1, let sign = key.first,
              sign.isLetter || sign.isNumber || sign.isPunctuation || sign.isSymbol else {
            return nil
        }
        self.init(keyCode, modifiers, key)
    }

    private init(_ keyCode: UInt16, _ modifiers: Modifiers, _ key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// "⌥⇧R"
    public var title: String { modifiers.signs + key }

    /// As `stored` wrote it; nil for anything else.
    public init?(stored: String?) {
        let parts = (stored ?? "").split(separator: " ")
        guard parts.count == 3, let keyCode = UInt16(parts[0]), let modifiers = UInt8(parts[1]) else {
            return nil
        }
        self.init(keyCode: keyCode, modifiers: Modifiers(rawValue: modifiers), key: String(parts[2]))
    }

    public var stored: String { "\(keyCode) \(modifiers.rawValue) \(key)" }
}
